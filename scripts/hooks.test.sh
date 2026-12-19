#!/usr/bin/env bash
# Tests for the Claude Code hooks in .claude/hooks/ — the scripts that run on
# every Bash call and every edit, where a bug doesn't fail a build but formats the
# wrong file, skips the push gate, or runs another repository's check.sh.
#
# Each hook runs as Claude Code runs it: a JSON payload on stdin, the exit code
# and stderr as the result. They run against scratch git repos with stubbed
# check.sh / swift-format / swiftlint / sibling hooks that log their calls, so
# the tests pin each hook's own decisions — which command is a push, which tree is
# gated, which files are re-linted — not the tools behind it. Plain bash, git and
# python3; no Swift toolchain. Run directly (scripts/hooks.test.sh) or via
# scripts/check.sh.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$REPO/.claude/hooks"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf '  ok   %s\n' "$1"; }
fail() {
  printf '  FAIL %s — %s\n' "$1" "$2"
  fails=1
}

# payload <field>=<value>...: a hook payload. `command`/`file_path` go under
# tool_input, `cwd` at the top level, as Claude Code sends them.
payload() {
  python3 - "$@" <<'PY'
import json, sys
out = {"tool_input": {}}
for arg in sys.argv[1:]:
    key, _, value = arg.partition("=")
    if key == "cwd":
        out["cwd"] = value
    else:
        out["tool_input"][key] = value
print(json.dumps(out))
PY
}

# run_hook <stdin> <cmd...>: run a hook; sets RC and ERR (its stderr).
run_hook() {
  local input="$1"
  shift
  RC=0
  ERR="$("$@" <<<"$input" 2>&1 >/dev/null)" || RC=$?
}

# expect <label> <rc> [<stderr substring>]: assert on the last run_hook.
expect() {
  if [ "$RC" != "$2" ]; then
    fail "$1" "exit $RC, wanted $2 (stderr: ${ERR:0:300})"
  elif [ -n "${3:-}" ] && [[ "$ERR" != *"$3"* ]]; then
    fail "$1" "stderr lacks [$3]: ${ERR:0:300}"
  else
    pass "$1"
  fi
}

# holds <label> <detail> <test...>: pass when the test command succeeds.
holds() {
  local label="$1" detail="$2"
  shift 2
  if "$@"; then pass "$label"; else fail "$label" "$detail"; fi
}
# Called through holds, which shellcheck cannot follow.
# shellcheck disable=SC2329
contains() { [[ "$1" == *"$2"* ]]; }
# shellcheck disable=SC2329
lacks() { [[ "$1" != *"$2"* ]]; }

# assert <label> <want> <got>
assert() {
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "wanted [$2], got [$3]"; fi
}

# new_repo <dir>: a git repo with one commit and an executable scripts/check.sh
# that appends "<dir> <args>" to $TMP/check.log and exits $CHECK_RC (default 0).
new_repo() {
  mkdir -p "$1/scripts"
  git -C "$1" init --quiet -b main
  git -C "$1" config user.email test@example.com
  git -C "$1" config user.name "Hook Test"
  git -C "$1" config commit.gpgsign false
  cat >"$1/scripts/check.sh" <<'SH'
#!/usr/bin/env bash
echo "$(pwd -P) $*" >>"$HOOK_TEST_TMP/check.log"
echo "FAIL stub-check" >&2
exit "${CHECK_RC:-0}"
SH
  chmod +x "$1/scripts/check.sh"
  git -C "$1" add -A
  git -C "$1" commit --quiet -m init
}
export HOOK_TEST_TMP="$TMP"
checks() { cat "$TMP/check.log" 2>/dev/null; }

# ---------------------------------------------------------------------------
echo "== hook-lib.sh =="
# shellcheck source=.claude/hooks/hook-lib.sh
source "$HOOKS/hook-lib.sh"
assert "file_path is read from tool_input" "/a/b.swift" "$(payload file_path=/a/b.swift | hook_file_path)"
assert "command is read from tool_input" "git push" "$(payload command='git push' | hook_command)"
assert "cwd is read from the top level" "/w" "$(payload cwd=/w | hook_cwd)"
assert "a missing field is empty" "" "$(payload command=ls | hook_file_path)"
assert "a payload that isn't JSON is empty, not an error" "" "$(echo 'not json' | hook_command)"
assert "an empty payload is empty" "" "$(hook_cwd </dev/null)"

# ---------------------------------------------------------------------------
echo "== push-gate.sh =="
PROJ="$TMP/proj"
new_repo "$PROJ"
PROJ="$(cd "$PROJ" && pwd -P)"
git -C "$PROJ" checkout --quiet -b feature
echo work >"$PROJ/work"
git -C "$PROJ" add work
git -C "$PROJ" commit --quiet -m work
git -C "$PROJ" update-ref refs/remotes/origin/main main

# gate <command> [cwd]: run push-gate.sh in a plain (non-remote) session.
gate() {
  rm -f "$TMP/check.log"
  run_hook "$(payload command="$1" cwd="${2:-$PROJ}")" \
    env -u CLAUDE_CODE_REMOTE TMPDIR="$TMP" CLAUDE_PROJECT_DIR="$PROJ" CHECK_RC="${CHECK_RC:-0}" \
    bash "$HOOKS/push-gate.sh"
}

for cmd in 'git status' 'git log --oneline' 'echo git-push' 'gh api repos/o/r/git/refs' \
  'mygit push' 'git pushy' 'git commit -m "fix the push gate"' 'git stash push' 'git log --grep push'; do
  gate "$cmd"
  expect "not a push: $cmd" 0
  assert "  …and check.sh did not run" "" "$(checks)"
done

for cmd in 'git push' 'git push -u origin feature' 'git -C . push' 'git add -A && git commit -m x; git push' \
  'git push 2>&1 | tail' 'git -c core.pager=cat --no-pager push origin feature'; do
  gate "$cmd"
  expect "a push runs the gate: $cmd" 0
  assert "  …in the project, with --portable" "$PROJ --portable" "$(checks)"
done

CHECK_RC=1 gate 'git push'
expect "a red check.sh blocks the push" 2 "push blocked: scripts/check.sh --portable failed"
holds "  …and quotes the failing lines" "$ERR" contains "$ERR" "FAIL stub-check"
holds "  …with no chained-command note for a bare push" "$ERR" lacks "$ERR" "Nothing in this Bash call ran"

CHECK_RC=1 gate 'git commit -am fix && git push'
expect "a blocked chained push says nothing in the call ran" 2 "Nothing in this Bash call ran"

CHECK_RC=1 gate 'BLURT_SKIP_PUSH_GATE=1 git push'
expect "BLURT_SKIP_PUSH_GATE=1 skips the gate" 0
assert "  …without running check.sh" "" "$(checks)"

# The tree being pushed is the one gated: a worktree's own check.sh, not the
# main checkout's.
WT="$TMP/wt"
git -C "$PROJ" worktree add --quiet -b wt-branch "$WT"
WT="$(cd "$WT" && pwd -P)"
echo more >"$WT/more"
git -C "$WT" add more
git -C "$WT" commit --quiet -m more
gate "cd $WT && git push"
expect "cd <worktree> && git push" 0
assert "  …gates the worktree" "$WT --portable" "$(checks)"
gate "cd \"$WT\" && git push"
assert "  …also with the directory quoted" "$WT --portable" "$(checks)"
gate 'git push' "$WT"
assert "a push from a worktree cwd gates the worktree" "$WT --portable" "$(checks)"
gate 'cd wt && git push' "$TMP"
assert "a relative cd resolves against the cwd" "$WT --portable" "$(checks)"

# Another repository's check.sh must never run: the hook is outside Claude
# Code's permission prompts.
OTHER="$TMP/other"
new_repo "$OTHER"
gate "cd $OTHER && git push"
expect "cd <another repo> && git push" 0
assert "  …runs this project's check.sh, not that repo's" "$PROJ --portable" "$(checks)"
gate "cd $TMP/nowhere && git push"
assert "a cd to a missing directory falls back to the project" "$PROJ --portable" "$(checks)"

# A push of origin/main's own tip from another branch is a failed branch step.
git -C "$PROJ" checkout --quiet -b stale main
gate 'git push -u origin stale'
expect "HEAD at origin/main's tip on another branch is blocked" 2 "origin/main's tip"
assert "  …before check.sh runs" "" "$(checks)"
for cmd in 'git push origin main:release/x' 'git push --delete origin old' 'git push --tags'; do
  gate "$cmd"
  expect "  …but a push naming what it sends passes: $cmd" 0
done
git -C "$PROJ" checkout --quiet main
gate 'git push'
expect "a push from main itself isn't a failed branch step" 0
git -C "$PROJ" checkout --quiet feature

# In a cloud session, a missing swift-format or SwiftLint blocks the push. PATH
# holds only links to the tools the hook needs, so neither linter is on it.
BIN="$TMP/bin"
mkdir -p "$BIN"
for tool in bash cat dirname env git grep head mktemp python3 rm tail; do
  # System copies first: a wrapper earlier on PATH may itself need PATH.
  ln -s "$(PATH="/usr/bin:/bin:$PATH" command -v "$tool")" "$BIN/$tool"
done
rm -f "$TMP/check.log"
run_hook "$(payload command='git push' cwd="$PROJ")" \
  env PATH="$BIN" CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$PROJ" "$BIN/bash" "$HOOKS/push-gate.sh"
expect "a cloud push without swift-format/swiftlint is blocked" 2 "swift-format swiftlint not installed"
assert "  …before check.sh runs" "" "$(checks)"
for tool in swift-format swiftlint; do printf '#!/bin/sh\n' >"$BIN/$tool" && chmod +x "$BIN/$tool"; done
run_hook "$(payload command='git push' cwd="$PROJ")" \
  env PATH="$BIN" CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$PROJ" "$BIN/bash" "$HOOKS/push-gate.sh"
expect "  …and passes once both are installed" 0

# A cold sandbox. Use a copy with no node_modules or .venv and only stub
# installers on PATH. The real tools must never run during a hook test.
echo "== session-start.sh =="
startup="$TMP/web/.claude/hooks"
mkdir -p "$startup"
cp "$HOOKS/session-start.sh" "$startup/"
for tool in npm pip3 go swift; do
  cat >"$BIN/$tool" <<'SH'
#!/bin/bash
echo "${0##*/} $*" >>"$INSTALL_LOG"
if [ "${0##*/}" = pip3 ]; then cat >>"$INSTALL_LOG"; fi
SH
  chmod +x "$BIN/$tool"
done
installs="$TMP/installs"
run_hook "" env PATH="$BIN" INSTALL_LOG="$installs" CLAUDE_CODE_REMOTE=false "$BIN/bash" "$startup/session-start.sh"
holds "local sessions leave tools alone" "installer ran" test ! -e "$installs"
run_hook "" env PATH="$BIN" INSTALL_LOG="$installs" CLAUDE_CODE_REMOTE=true "$BIN/bash" "$startup/session-start.sh"
expect "a cold web session runs the bootstrap" 0
assert "all npm installs disable lifecycle scripts" 3 "$(grep -c '^npm .*--ignore-scripts' "$installs")"
assert "npm fallback versions are pinned" 2 "$(grep -Ec '^npm install .*@[0-9]+\.[0-9]+\.[0-9]+$' "$installs")"
assert "only hashed wheels are installed" 3 "$(grep -c '^pip3 .*--only-binary=:all: .*--require-hashes' "$installs")"
assert "each wheel has a version and digest" 3 "$(grep -Ec '==[0-9.]+ --hash=sha256:[0-9a-f]{64}$' "$installs")"
holds "actionlint is pinned" "no tagged Go install" grep -Eq '^go install .+@v[0-9]+\.[0-9]+\.[0-9]+$' "$installs"

# ---------------------------------------------------------------------------
echo "== bash-swift-edits.sh =="
# A copy of the hook beside stub swift-format.sh / swiftlint.sh / swift-budgets.sh
# that log the file they were given, so the test sees exactly what it selected.
SB="$TMP/sbhooks"
mkdir -p "$SB"
cp "$HOOKS/bash-swift-edits.sh" "$HOOKS/hook-lib.sh" "$SB/"
for stub in swift-format swiftlint swift-budgets; do
  cat >"$SB/$stub.sh" <<SH
#!/usr/bin/env bash
source "\$(dirname "\$0")/hook-lib.sh"
f="\$(hook_file_path)"
echo "$stub \${f#"\$CLAUDE_PROJECT_DIR"/}" >>"\$HOOK_TEST_TMP/lint.log"
if [ "$stub" = swiftlint ] && grep -q LINT_ME "\$f"; then echo "finding in \$f" >&2; exit 2; fi
exit 0
SH
done
ED="$TMP/edits"
new_repo "$ED"
ED="$(cd "$ED" && pwd -P)"
# Named so that, read as an entry of its own, the rename's source path ("xx New.swift",
# its status the first two characters) would name New.swift a second time.
printf 'old\n' >"$ED/xx New.swift"
printf 'kept\n' >"$ED/Kept.swift"
printf 'gone\n' >"$ED/Gone.swift"
git -C "$ED" add -A
git -C "$ED" commit --quiet -m swift

edits() {
  rm -f "$TMP/lint.log"
  run_hook "$(payload command=x cwd="${2:-$ED}")" env CLAUDE_PROJECT_DIR="$ED" bash "$SB/bash-swift-edits.sh" "$1"
}
linted() { sort "$TMP/lint.log" 2>/dev/null | tr '\n' ';'; }
mark_file() { echo "$(git -C "$ED" rev-parse --absolute-git-dir)/claude-bash-swift-mark"; }
# Files a test writes are dated after the mark by an explicit future mtime, so
# the test doesn't depend on the filesystem's timestamp resolution.
future() { touch -t 209901010000 "$@"; }

edits check
expect "check without a mark is a no-op" 0
assert "  …and lints nothing" "" "$(linted)"

edits mark
holds "mark stamps the git dir" "no $(mark_file)" test -f "$(mark_file)"
edits check
expect "a command that wrote no Swift" 0
assert "  …lints nothing" "" "$(linted)"
holds "  …and check clears the mark" "mark left" test ! -f "$(mark_file)"

# An earlier edit (dated before the mark) is not re-linted; new, modified,
# renamed and space-named Swift is; deletions and non-Swift files are not.
printf 'earlier\n' >>"$ED/Kept.swift"
touch -t 200001010000 "$ED/Kept.swift"
edits mark
git -C "$ED" mv "xx New.swift" Renamed.swift
printf 'new\n' >"$ED/New.swift"
printf 'spaced\n' >"$ED/With Space.swift"
mkdir -p "$ED/Sub"
printf 'nested\n' >"$ED/Sub/Nested.swift"
printf 'not swift\n' >"$ED/notes.txt"
git -C "$ED" rm --quiet Gone.swift
future "$ED/Renamed.swift" "$ED/New.swift" "$ED/With Space.swift" "$ED/Sub/Nested.swift" "$ED/notes.txt"
edits check
expect "a command that wrote Swift" 0
assert "  …runs all three hooks on each written file, and only those" \
  "$(for f in New.swift Renamed.swift Sub/Nested.swift 'With Space.swift'; do
    for h in swift-budgets swift-format swiftlint; do echo "$h $f"; done
  done | sort | tr '\n' ';')" "$(linted)"
git -C "$ED" add -A
git -C "$ED" commit --quiet -m wrote

# Lint findings come back as exit 2 with the finding; formatting still ran.
edits mark
printf 'LINT_ME\n' >"$ED/Bad.swift"
future "$ED/Bad.swift"
edits check
expect "a finding is handed back with exit 2" 2 "finding in $ED/Bad.swift"
holds "  …saying the file was formatted" "$ERR" contains "$ERR" "was formatted"
git -C "$ED" add -A
git -C "$ED" commit --quiet -m bad

# A file mid-conflict holds markers no formatter should touch.
git -C "$ED" checkout --quiet -b side
printf 'side\n' >"$ED/New.swift"
git -C "$ED" commit --quiet -am side
git -C "$ED" checkout --quiet main
printf 'main\n' >"$ED/New.swift"
git -C "$ED" commit --quiet -am main
git -C "$ED" merge --quiet side >/dev/null 2>&1
edits mark
future "$ED/New.swift"
edits check
expect "a conflicted file" 0
assert "  …is left alone" "" "$(linted)"
git -C "$ED" merge --abort

# A checkout that rewrites a tree is not an edit.
edits mark
for i in $(seq 1 41); do printf 'x\n' >"$ED/Many$i.swift"; done
future "$ED"/Many*.swift
edits check
expect "more than 40 changed files" 0 "41 Swift files changed in one Bash call"
assert "  …are not formatted one by one" "" "$(linted)"
rm -f "$ED"/Many*.swift

edits check "$TMP"
expect "a cwd outside any checkout is a no-op" 0
edits bogus
expect "an unknown mode is not an error" 0 "usage:"

# ---------------------------------------------------------------------------
echo "== swift-format.sh / swiftlint.sh / swift-budgets.sh =="
STUBS="$TMP/stubs"
mkdir -p "$STUBS"
cat >"$STUBS/swiftlint" <<'SH'
#!/bin/sh
echo "swiftlint $*" >>"$HOOK_TEST_TMP/tool.log"
echo "x.swift:1:1: error: Stub Violation"
SH
cat >"$STUBS/swift-format" <<'SH'
#!/bin/sh
echo "swift-format $*" >>"$HOOK_TEST_TMP/tool.log"
SH
chmod +x "$STUBS"/*
printf 'let x = 1\n' >"$TMP/X.swift"
printf 'text\n' >"$TMP/notes.md"

# edit_hook <hook> <file>: run a PostToolUse edit hook with the stub tools first on
# PATH and no xcrun, so swift-format-lib.sh picks the stub on a Mac too.
edit_hook() {
  rm -f "$TMP/tool.log"
  # shellcheck disable=SC2016 # $0 expands in the inner bash, by design
  run_hook "$(payload file_path="$2")" env PATH="$STUBS:$PATH" CLAUDE_PROJECT_DIR="$REPO" \
    bash -c 'xcrun() { return 1; }; export -f xcrun; exec bash "$0"' "$HOOKS/$1"
}
tools() { cat "$TMP/tool.log" 2>/dev/null; }

for hook in swift-format.sh swiftlint.sh swift-budgets.sh; do
  edit_hook "$hook" "$TMP/notes.md"
  expect "$hook ignores a non-Swift file" 0
  edit_hook "$hook" "$TMP/Missing.swift"
  expect "$hook ignores a Swift file that no longer exists" 0
  assert "  …without running a tool" "" "$(tools)"
done
edit_hook swift-format.sh "$TMP/X.swift"
expect "swift-format.sh formats an edited Swift file" 0
assert "  …in place, with the repo's configuration" \
  "swift-format format -i --configuration $REPO/.swift-format $TMP/X.swift" "$(tools)"
edit_hook swiftlint.sh "$TMP/X.swift"
expect "swiftlint.sh hands findings back with exit 2" 2 "Stub Violation"
assert "  …from a --strict lint of that file" "swiftlint lint --strict --quiet -- $TMP/X.swift" "$(tools)"
edit_hook swift-budgets.sh "$TMP/X.swift"
expect "swift-budgets.sh passes a small file" 0

# A worktree of the project: $CLAUDE_PROJECT_DIR stays the main checkout, so the
# budgets must still find the file in scope, through the worktree's own scripts.
BPROJ="$TMP/budgets-proj"
new_repo "$BPROJ"
cp "$REPO"/scripts/check-swift-size.sh "$REPO"/scripts/check-swift-lint-lite.sh \
  "$REPO"/scripts/check-test-clock.sh "$BPROJ/scripts/"
[ ! -f "$REPO/scripts/lib.sh" ] || cp "$REPO/scripts/lib.sh" "$BPROJ/scripts/"
git -C "$BPROJ" add -A
git -C "$BPROJ" commit --quiet -m scripts
git -C "$BPROJ" worktree add --quiet "$TMP/budgets-wt" -b wt
mkdir -p "$TMP/budgets-wt/Sources/X"
for _ in $(seq 401); do echo 'let x = 1'; done >"$TMP/budgets-wt/Sources/X/Big.swift"
run_hook "$(payload file_path="$TMP/budgets-wt/Sources/X/Big.swift")" \
  env CLAUDE_PROJECT_DIR="$BPROJ" bash "$HOOKS/swift-budgets.sh"
expect "swift-budgets.sh checks a file edited in a worktree" 2 "file_length"

if [ "$fails" -eq 0 ]; then
  echo "hooks: all tests passed"
else
  echo "hooks: TESTS FAILED"
fi
exit "$fails"
