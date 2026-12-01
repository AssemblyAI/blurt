#!/usr/bin/env bash
# Pre/PostToolUse hook on Bash: give Swift files a shell command wrote the same
# swift-format, SwiftLint and size/lint-lite/test-clock treatment an Edit gets.
#
#   bash-swift-edits.sh mark    (PreToolUse)  stamp the time the command starts
#   bash-swift-edits.sh check   (PostToolUse) run swift-format.sh, swiftlint.sh and
#                                             swift-budgets.sh on every changed
#                                             .swift file written since the stamp
#
# Those three hooks fire only on Edit/Write, and sessions kept editing Swift some
# other way — a python heredoc's `open(p, 'w').write(…)`, `sed -i`, a regex
# conflict resolve — so the file reached CI unformatted and unlinted (a month of
# cloud sessions did it in at least eight). The hookify rule that warned about it
# needed a plugin cloud sessions don't have; this needs nothing but the hooks
# already here, and fixes the formatting rather than asking for it.
#
# "Changed" is `git status`: modified, added or untracked, never an unmerged path
# (a file mid-conflict holds markers no formatter should touch). The stamp keeps a
# command that wrote nothing from re-linting files an earlier Edit already
# handled. Advisory, like the hooks it calls: lint findings come back to Claude
# with exit 2; the command's own result stands.
set -euo pipefail

# shellcheck source=.claude/hooks/hook-lib.sh
source "$(dirname "$0")/hook-lib.sh"

mode="${1:-}"
here="$(cd "$(dirname "$0")" && pwd)"
payload="$(cat)"

project="${CLAUDE_PROJECT_DIR:-$(cd "$here/../.." && pwd)}"
dir="$(hook_cwd <<<"$payload")"
root="$(git -C "${dir:-$project}" rev-parse --show-toplevel 2>/dev/null || true)"
[ -n "$root" ] && [ -x "$root/scripts/check.sh" ] || exit 0
mark="$(git -C "$root" rev-parse --absolute-git-dir)/claude-bash-swift-mark"

case "$mode" in
  mark)
    touch "$mark"
    exit 0
    ;;
  check) : ;;
  *)
    echo "usage: $0 mark|check" >&2
    exit 0
    ;;
esac
[ -f "$mark" ] || exit 0

# Porcelain v1 with -z: "XY path\0", a rename's source path after it.
files=()
while IFS= read -r -d '' entry; do
  status="${entry:0:2}"
  path="${entry:3}"
  case "$status" in
    R* | C*) IFS= read -r -d '' _ || true ;;
  esac
  case "$status" in
    *U* | AA | DD | *D) continue ;;
  esac
  case "$path" in
    *.swift) : ;;
    *) continue ;;
  esac
  [ -f "$root/$path" ] && [ "$root/$path" -nt "$mark" ] && files+=("$root/$path")
done < <(git -C "$root" status --porcelain -z --untracked-files=all 2>/dev/null)
rm -f "$mark"
[ "${#files[@]}" -gt 0 ] || exit 0

# A checkout or reset that rewrites a whole tree is not an edit; past this many
# files, say so rather than spend minutes linting what the branch already had.
if [ "${#files[@]}" -gt 40 ]; then
  echo "note: ${#files[@]} Swift files changed in one Bash call — not formatting them all; run scripts/check.sh --portable before pushing." >&2
  exit 0
fi

findings=""
for file in "${files[@]}"; do
  one="$(python3 -c 'import json,sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$file")"
  CLAUDE_PROJECT_DIR="$root" bash "$here/swift-format.sh" <<<"$one" || true
  for hook in swiftlint.sh swift-budgets.sh; do
    out="$(CLAUDE_PROJECT_DIR="$root" bash "$here/$hook" <<<"$one" 2>&1 >/dev/null || true)"
    findings+="${out:+${findings:+$'\n'}$out}"
  done
done

if [ -n "$findings" ]; then
  {
    echo "Swift written by a shell command was formatted; these findings remain (fix them with Edit, which re-runs the hooks):"
    printf '%s\n' "$findings"
  } >&2
  exit 2
fi
exit 0
