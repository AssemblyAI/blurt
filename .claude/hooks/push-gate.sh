#!/usr/bin/env bash
# PreToolUse hook: run `scripts/check.sh --portable` before a `git push`, and
# block the push when it fails.
#
# CLAUDE.md's first rule for a fast green is "run check.sh --portable before every
# push", and the PRs that broke it are the ones that needed another ~21-minute CI
# run for something it would have named in ~20 s: jscpd clones (#384, #392, #420,
# #422), the size budgets after merging main into a branch (#363, #378 — a merge
# fires no edit hook), the lint-lite rules (#414, #422, #425), and — with the
# Linux Swift toolchain and SwiftLint the SessionStart hook installs —
# swift-format, `swiftlint lint --strict` (#434) and design-sync. A rule an agent
# has to remember is skipped exactly when it is in a hurry; this makes it the push.
#
# Exit 2 blocks the Bash call and hands Claude the failing checks. To push anyway
# (a docs-only fix-up while an unrelated check is red on main, say), prefix the
# command with BLURT_SKIP_PUSH_GATE=1 and say why in the PR.
set -euo pipefail

# shellcheck source=.claude/hooks/hook-lib.sh
source "$(dirname "$0")/hook-lib.sh"

# The payload is read twice (the command, then the cwd), so keep it.
payload="$(cat)"
cmd="$(hook_command <<<"$payload")"
# `git push` anywhere in the command line, including after `&&` or `;`.
# `git`, then only global options (`-C dir`, `-c k=v`, `--no-pager`), then `push`.
# Not any text: `git commit -m "fix the push gate"` or `git stash push` named a
# subcommand first, and gating them blocked a commit whenever check.sh was red.
grep -qE '(^|[^[:alnum:]_./-])git([[:space:]]+(-C|-c|--git-dir|--work-tree|--namespace)[[:space:]]+[^[:space:];&|]+|[[:space:]]+-[^[:space:];&|]*)*[[:space:]]+push([[:space:]]|$)' <<<"$cmd" || exit 0
case "$cmd" in
  *BLURT_SKIP_PUSH_GATE=1*) exit 0 ;;
esac

# Check the tree being pushed, not the project the session started in: from a
# `git worktree`, $CLAUDE_PROJECT_DIR is still the main checkout, so the gate
# passed or failed on main's state (once, on clones in main's .git/rr-cache) and
# never looked at the branch going out. The push runs where a leading `cd DIR &&`
# puts it, else in the session's cwd; the gate runs at that tree's top level,
# falling back to the project dir when neither is a checkout of this repo.
project="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
dir="$(hook_cwd <<<"$payload")"
dir="${dir:-$project}"
# The command past a leading `cd DIR &&`, which is how a push names its tree, not
# a second command riding along.
body="$cmd"
if [[ "$cmd" =~ ^[[:space:]]*cd[[:space:]]+(\"([^\"]+)\"|\'([^\']+)\'|([^[:space:]\;\&\|]+))[[:space:]]*(\&\&|\;) ]]; then
  target="${BASH_REMATCH[2]}${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
  body="${cmd:${#BASH_REMATCH[0]}}"
  case "$target" in
    /*) dir="$target" ;;
    *) dir="$dir/$target" ;;
  esac
fi
# Only this repository's own checkouts — the project or one of its worktrees,
# which share its git common dir. A hook runs outside Claude Code's permission
# prompts, so running the check.sh of whatever tree the command names would let
# `cd /some/other/repo && git push` execute that repo's script unprompted (and
# gate the push on the wrong tree).
common_dir() {
  git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true
}
root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -z "$root" ] || [ ! -x "$root/scripts/check.sh" ] \
  || [ "$(common_dir "$root")" != "$(common_dir "$project")" ]; then
  root="$project"
fi
# Whether anything besides the push rode along in this one Bash call. The gate
# runs before the command, so blocking it blocks all of it: an edit chained ahead
# of the push (`python3 fix.py && git commit -am … && git push`) never ran, and
# sessions read the gate's failures as being about a tree they thought they had
# already fixed.
chained=""
if grep -qE '(&&|;|\|\|)' <<<"$body"; then
  chained="Nothing in this Bash call ran — not the commands chained before \`git push\` either. Run any fix as its own call, then push."
fi

# A push of origin/main's own tip is a branch step that failed, not work: a
# `git checkout -b X` that died because X existed, chained into `commit && push`,
# once pushed main's tip to a feature branch. A refspec (`main:release/…`, the
# release skill's), a delete or a tag push names what it sends, so those pass.
if ! grep -qE -- '--delete|--tags|[^[:space:]]:[^[:space:]]' <<<"$cmd"; then
  head_sha="$(git -C "$root" rev-parse -q --verify HEAD 2>/dev/null || true)"
  main_sha="$(git -C "$root" rev-parse -q --verify origin/main 2>/dev/null || true)"
  branch="$(git -C "$root" symbolic-ref -q --short HEAD 2>/dev/null || true)"
  if [ -n "$head_sha" ] && [ "$head_sha" = "$main_sha" ] && [ "$branch" != "main" ]; then
    {
      echo "push blocked: HEAD on '${branch:-detached}' is origin/main's tip, so there is nothing of yours to push."
      echo "A branch step probably failed (\`git checkout -b\` on a name that exists); use \`git checkout -B\`, commit, then push."
      [ -z "$chained" ] || echo "$chained"
    } >&2
    exit 2
  fi
fi

# In a cloud session the SessionStart hook installs swift-format and SwiftLint,
# and check.sh treats a missing one as a skip note — right on a laptop, wrong
# here, where a missing tool means the hook didn't finish and the push would go
# out with Swift formatting and lint unchecked. Five sessions in a month did
# exactly that after running install-linux-swift.sh alone, which installs no
# SwiftLint.
if [ "${CLAUDE_CODE_REMOTE:-}" = "true" ]; then
  missing=""
  for tool in swift-format swiftlint; do
    command -v "$tool" >/dev/null 2>&1 || missing+="${missing:+ }$tool"
  done
  if [ -n "$missing" ]; then
    {
      echo "push blocked: $missing not installed, so check.sh --portable would skip it and CI would be the first to lint."
      echo "Re-run the SessionStart hook (install-linux-swift.sh alone installs no SwiftLint):"
      echo "  CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR=\"\$PWD\" .claude/hooks/session-start.sh"
      [ -z "$chained" ] || echo "$chained"
    } >&2
    exit 2
  fi
fi

log="$(mktemp "${TMPDIR:-/tmp}/push-gate.XXXXXX")"
if (cd "$root" && scripts/check.sh --portable) >"$log" 2>&1; then
  rm -f "$log"
  exit 0
fi

{
  echo "push blocked: scripts/check.sh --portable failed (full log: $log)."
  echo "Fix every failure below in one commit, then push again — each push restarts CI's ~21-minute run."
  [ -z "$chained" ] || echo "$chained"
  echo "---"
  # The failures with their messages, then check.sh's closing summary.
  grep -E '^(error|FAIL|  FAIL|==> FAILED|  - |✗)|: (modifier_order|no_empty_block|NoBlockComments|catch-where): |Clone found|over SwiftLint' "$log" | head -40 || true
  echo "---"
  tail -15 "$log"
} >&2
exit 2
