#!/bin/bash
# Run the XCUITest integration suite (BlurtUITests) against a Debug build of the
# Blurt app launched in UI-test mode (the `-BlurtUITest` harness in
# the UITest*.swift files). macOS-only; needs Xcode. See App/Blurt/BlurtUITests/.
#
# check.sh runs this same suite as part of the required gate; this script is the
# standalone entry point (faster to iterate on, no engine/lint steps first).
#
#   scripts/uitest.sh                                         # the whole suite
#   scripts/uitest.sh -only-testing:BlurtUITests/SettingsUITests   # a selection
#
# Arguments, if any, replace the default `-only-testing:BlurtUITests` as the
# test selection (`-only-testing:` / `-skip-testing:`): CI's ui-tests matrix runs
# three shards with --shard a|b|c. With BLURT_UITEST_RESULTS set, a selection
# that ran no tests fails rather than passing empty — a renamed class must not
# quietly drop out of a shard's list.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$REPO_ROOT/App/Blurt"

export OS_ACTIVITY_MODE=disable

# For `pretty_xcodebuild` and `generate_mac_project`, as dev-build.sh does. (check.sh keeps its own copy on
# purpose — see the `die_check` note there.)
# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"

# XCUITest cannot activate Blurt while the Mac screen is locked
# (`elementWindow(25) is lower than shield(2001)`), hanging 60 s per test.
# Fail fast locally when Quartz reports the session is locked.
if [ -z "${CI:-}" ] && python3 -c '
import sys
try:
    import Quartz
except Exception:
    sys.exit(1)
d = Quartz.CGSessionCopyCurrentDictionary() or {}
sys.exit(0 if d.get("CGSSessionScreenIsLocked") else 1)
' 2>/dev/null; then
  die "the Mac screen is locked (CGSSessionScreenIsLocked=True); unlock it before running BlurtUITests"
fi

pretty_xcodebuild
generate_mac_project

echo "==> xcodebuild test (BlurtUITests)"
cd "$APP_DIR"
set -o pipefail
# Ad-hoc signing (identity "-", signing ALLOWED) — NOT disabled. A UI-test
# runner must carry a real code signature: the linker-only ad-hoc that
# CODE_SIGNING_ALLOWED=NO leaves behind omits the `get-task-allow` entitlement
# the test infrastructure needs to attach, so the runner is SIGKILLed before it
# connects. Ad-hoc signing embeds it (and the app under test only ever runs from
# DerivedData). The Developer ID cert still isn't required: the app target's
# "Install to /Applications" post-build script skips itself under the "-"
# identity (see project.yml), so nothing tries to sign with it.
# -testPlan Blurt: run under Blurt.xctestplan, which runs each UI test once (a
# failure is red, never retried) and keeps screenshots + attachments on the
# .xcresult for debugging a failure on CI.
# BLURT_UITEST_RESULTS names where that .xcresult goes (CI uploads it when the
# job fails); unset, xcodebuild keeps it in DerivedData as usual. xcodebuild
# refuses to write over an existing bundle, so a stale one is removed first.
# Tested with $#, not the array: bash 3.2 (/bin/bash on macOS) calls an empty
# array unbound under `set -u`.
if [ "${1:-}" = --shard ]; then
  # Balanced across 4 CI shards so every shard finishes around the same wall
  # time while staying within 10 concurrent Mac runners:
  #   a — starts at t=0 and also runs the leak scan on its built app.
  #   b — starts at t=0 and gets every class outside a, c and d (so new test
  #       classes are always covered without editing this script).
  #   c — starts when lint frees its runner (~1.5m).
  #   d — starts when live-tests frees its runner (~3.5m).
  shard_a=(KeysAndReadAloudUITests APIKeySheetUITests LiveRecordingUITests)
  shard_c=(TranscriptionUITests CommandPipelineUITests KeysLiveUpdateUITests)
  shard_d=(SettingsUITests ReadAloudSettingsUITests ReadyAccessibilityAuditUITests ReadAloudFlowsUITests)
  case "${2:-}" in
    a) SELECTION=("${shard_a[@]/#/-only-testing:BlurtUITests/}") ;;
    b)
      SELECTION=(-only-testing:BlurtUITests)
      for suite in "${shard_a[@]}" "${shard_c[@]}" "${shard_d[@]}"; do
        SELECTION+=("-skip-testing:BlurtUITests/$suite")
      done
      ;;
    c) SELECTION=("${shard_c[@]/#/-only-testing:BlurtUITests/}") ;;
    d) SELECTION=("${shard_d[@]/#/-only-testing:BlurtUITests/}") ;;
    *) die "expected --shard a, b, c or d" ;;
  esac
elif [ "$#" -eq 0 ]; then
  SELECTION=(-only-testing:BlurtUITests)
else
  SELECTION=("$@")
fi
RESULT_FLAGS=()
if [ -n "${BLURT_UITEST_RESULTS:-}" ]; then
  rm -rf "$BLURT_UITEST_RESULTS"
  RESULT_FLAGS=(-resultBundlePath "$BLURT_UITEST_RESULTS")
fi
if [ -n "${BLURT_UI_DERIVED:-}" ]; then
  RESULT_FLAGS+=(-derivedDataPath "$BLURT_UI_DERIVED")
fi
xcodebuild \
  -disableAutomaticPackageResolution -project Blurt.xcodeproj \
  -scheme Blurt \
  -testPlan Blurt \
  -configuration Debug \
  -destination "platform=macOS,arch=$(uname -m)" \
  "${SELECTION[@]}" \
  ${RESULT_FLAGS[@]+"${RESULT_FLAGS[@]}"} \
  COMPILER_INDEX_STORE_ENABLE=NO \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  test | "${PRETTY[@]}"

if [ -n "${BLURT_UITEST_RESULTS:-}" ]; then
  TOTAL="$(xcrun xcresulttool get test-results summary --path "$BLURT_UITEST_RESULTS" \
    | python3 -c 'import json, sys; print(json.load(sys.stdin).get("totalTestCount", ""))')"
  case "$TOTAL" in
    '' | *[!0-9]* | 0)
      echo "error: the selection (${SELECTION[*]}) ran no tests (totalTestCount='${TOTAL}')" >&2
      exit 1
      ;;
  esac
  echo "==> ${TOTAL} tests in this selection"
fi
echo "==> ok"
