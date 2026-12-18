#!/usr/bin/env bash
# Request bump branches on GitHub. The workflows own version selection,
# signing and publication. Each bump still needs its own PR and approvals.
set -euo pipefail

usage() {
  echo "Usage: scripts/release.sh mac|ios|both"
  echo "Request the next Mac patch, the next TestFlight build, or both from main."
}

[ "$#" -eq 1 ] || {
  usage >&2
  exit 2
}
case "$1" in
  mac | ios | both) ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

command -v gh >/dev/null || {
  echo "Install the GitHub CLI (gh) to request a bump." >&2
  exit 1
}
repo="${BLURT_REPO:-AssemblyAI/blurt}"
status=0
dispatch() {
  local target="$1" workflow="$2" input="$3"
  # An explicit empty input selects the workflow default without a gh prompt.
  if gh workflow run "$workflow" --repo "$repo" --ref main -f "$input="; then
    echo "$target bump requested. Open the PR from the completed run's summary."
  else
    echo "Could not confirm the $target bump. Check Actions before retrying scripts/release.sh $target." >&2
    status=1
  fi
}

if [ "$1" != ios ]; then dispatch mac release-bump.yml version; fi
if [ "$1" != mac ]; then dispatch ios testflight-bump.yml build; fi
exit "$status"
