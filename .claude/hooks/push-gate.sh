#!/usr/bin/env bash
# PreToolUse hook: run `scripts/check.sh --portable` before a `git push`, and
# block the push when it fails.
#
# CLAUDE.md's first rule for a fast green is "run check.sh --portable before every
# push", and the PRs that broke it are the ones that needed another ~37-minute CI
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
# `git`, then any options (`-C dir`), then `push`, all within one command of the line.
grep -qE '(^|[^[:alnum:]_./-])git[[:space:]]([^;&|]*[[:space:]])?push([[:space:]]|$)' <<<"$cmd" || exit 0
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
if [[ "$cmd" =~ ^[[:space:]]*cd[[:space:]]+(\"([^\"]+)\"|\'([^\']+)\'|([^[:space:]\;\&\|]+))[[:space:]]*(\&\&|\;) ]]; then
  target="${BASH_REMATCH[2]}${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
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
log="$(mktemp "${TMPDIR:-/tmp}/push-gate.XXXXXX")"
if (cd "$root" && scripts/check.sh --portable) >"$log" 2>&1; then
  rm -f "$log"
  exit 0
fi

{
  echo "push blocked: scripts/check.sh --portable failed (full log: $log)."
  echo "Fix every failure below in one commit, then push again — each push restarts CI's ~37-minute run."
  echo "---"
  # The failures with their messages, then check.sh's closing summary.
  grep -E '^(error|FAIL|  FAIL|==> FAILED|  - |✗)|: (modifier_order|no_empty_block|NoBlockComments|catch-where): |Clone found|over SwiftLint' "$log" | head -40 || true
  echo "---"
  tail -15 "$log"
} >&2
exit 2
