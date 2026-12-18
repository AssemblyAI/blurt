#!/bin/bash
# Fail when a CI job left the checkout dirty: a tracked file changed, or an
# untracked file that no .gitignore rule covers.
#
#   scripts/check-clean-worktree.sh
#
# check.yml runs this as the last step of every job that builds or tests. A
# test that writes a fixture into the source tree, a generator whose output
# drifted from what is committed, or a tool that drops a cache or report beside
# the sources all pass their own step. On a developer's Mac that same file then
# shows up in `git status`, and gets committed by accident or puzzled over. The
# xcodegen drift check catches one instance of this; this catches the class.
#
# The fix is one of: write the file under $RUNNER_TEMP or a gitignored
# directory, commit the regenerated output, or (for a genuine build artefact)
# add an ignore rule. check.sh's "ignore rules don't shadow tracked files" check
# keeps that last one from hiding a tracked file.
#
# The advisory formatter works on a separate copy under RUNNER_TEMP.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

status="$(git status --porcelain=v1 --untracked-files=normal --ignore-submodules=none)"
if [ -z "$status" ]; then
  echo "worktree clean"
  exit 0
fi

echo "::error::this job left tracked changes or untracked files in the checkout (see scripts/check-clean-worktree.sh)"
printf '%s\n' "$status"
# The content of a tracked change says which step wrote it; cap it so a
# regenerated project file can't bury the summary above.
git --no-pager diff --stat
git --no-pager diff | head -200
exit 1
