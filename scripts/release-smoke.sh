#!/bin/bash
# On CI this runs on a clean runner without signing or write access.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"

# Best-effort launch check: Blurt is a GUI app (wants Accessibility/mic, shows
# an overlay) so it can't run headless — this only catches a build that dies on
# launch. The human release-install.sh step remains the real functional gate.
# NOTE: pkill below also terminates any Blurt the maintainer had running.
crash_list() {
  local dir="$HOME/Library/Logs/DiagnosticReports"
  [ -d "$dir" ] || return 0
  find "$dir" -maxdepth 1 -name 'Blurt*' -print 2>/dev/null | sort || true
}
# Echo the crash reports that appeared since the listing in $1 (a `crash_list`
# snapshot). One definition: both smoke-test exits ask the same question, and a
# copy of the comm/printf pairing at each was a chance for them to disagree about
# what "new" means.
new_crashes() {
  comm -13 <(printf '%s\n' "$1") <(printf '%s\n' "$(crash_list)")
}
smoke_launch() {
  local app="$1" before new
  # Quit any Blurt the maintainer already has running so the checks below
  # reflect the freshly-built staged instance — `open` would otherwise just
  # reactivate the existing one, and `pgrep -x Blurt` can't tell them apart.
  if pgrep -x Blurt >/dev/null; then
    info "smoke test: quitting an already-running Blurt first"
    osascript -e 'tell application "Blurt" to quit' >/dev/null 2>&1 || true
    pkill -x Blurt >/dev/null 2>&1 || true
    sleep 1
  fi
  before="$(crash_list)"
  open -gn "$app" || die "smoke test: could not launch $app"
  sleep 2
  if ! pgrep -x Blurt >/dev/null; then
    new="$(new_crashes "$before")"
    die "smoke test: Blurt exited within 2s of launch${new:+ (new crash report: $new)}"
  fi
  sleep 3
  new="$(new_crashes "$before")"
  osascript -e 'tell application "Blurt" to quit' >/dev/null 2>&1 || true
  sleep 1
  pkill -x Blurt >/dev/null 2>&1 || true
  [ -z "$new" ] || die "smoke test: new crash report(s) after launch: $new"
  info "smoke test: launched, stayed up 5s, no crash report"
}

step "Launch smoke test"
if [ "$#" -eq 1 ]; then
  smoke_launch "$1"
else
  dir="$REPO_ROOT/build/release"
  version="$(require_project_version "$REPO_ROOT/App/Blurt/project.yml")"
  dmg="Blurt-$version.dmg"
  verify_against_sums "$dir/SHA256SUMS" "$dir" "$dmg"
  mount="$(mktemp -d)"
  trap 'hdiutil detach "$mount" >/dev/null 2>&1 || true; rmdir "$mount" || true' EXIT
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dir/$dmg" >/dev/null
  codesign --verify --strict --deep "$mount/Blurt.app"
  smoke_launch "$mount/Blurt.app"
fi
