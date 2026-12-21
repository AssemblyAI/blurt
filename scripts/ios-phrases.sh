#!/bin/bash
# Compare every Space commit made by Apple and Blurt. Enable the English US
# and Blurt keyboards on the simulator first (evals/keyboard-usage/README.md).
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=scripts/ios-lib.sh
source scripts/ios-lib.sh

split="${1:-dev}"
case "$split" in
  dev | test) ;;
  *)
    echo "usage: scripts/ios-phrases.sh [dev|test]" >&2
    exit 2
    ;;
esac
ios_require_device ios-phrases
ios_wait_booted "$UDID"
ios_generate_project
ios_build_install "$UDID" "$IOS_DERIVED"
run="$(mktemp -d "$IOS_DERIVED/phrases-$split.XXXXXX")"
echo "Comparing $split on $NAME (iOS $(ios_device_runtime "$UDID")), logs in $run"
TEST_RUNNER_BLURT_PHRASES="$split" xcodebuild test "${IOS_PROJECT_ARGS[@]}" \
  -scheme BlurtiOSProbe -only-testing:BlurtiOSProbe/KeyboardPhraseProbe \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$IOS_DERIVED" \
  "${IOS_SIM_SIGNING[@]}" -resultBundlePath "$run/test.xcresult" -collect-test-diagnostics never \
  2>&1 | tee "$run/probe.log" | grep -E '^PHRASE\||MISSED TAP|error:|TEST (FAILED|SUCCEEDED)'
evals/.venv/bin/python evals/keyboard-usage/phrases.py "$split" "$run/probe.log" "$run/probe.log"
