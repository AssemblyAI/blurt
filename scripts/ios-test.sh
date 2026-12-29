#!/bin/bash
# Run the iPhone app's unit tests (BlurtiOSTests) on a simulator.
#
#   scripts/ios-test.sh                          # tests + the line-coverage gate
#   BLURT_IOS_SANITIZER=thread scripts/ios-test.sh   # tests under ThreadSanitizer
#   BLURT_IOS_SANITIZER=address scripts/ios-test.sh  # tests under AddressSanitizer
#   BLURT_SIM_DEVICE="iPhone 17" scripts/ios-test.sh
#   BLURT_IOS_BUILD_ONLY=1 scripts/ios-test.sh       # build the tests, keep the log, run nothing
#
# Hosted by the app, signed ad hoc, on the named simulator or whichever iPhone
# this Mac (or CI runner) has. The engine's own tests are `swift test`
# (scripts/check.sh); these cover the iPhone code's pure logic — the App Group
# contract, the keyboard's rules, term packs. The per-test log is in the
# result bundle the last line names. A failure never triggers xcodebuild's
# sysdiagnose collection (`-collect-test-diagnostics never`): that step takes
# ten minutes on this simulator and the result bundle already says what failed.
#
# The same gates the engine's suite runs under in check.sh: warnings are errors
# (project.yml), a plain run must hold BlurtiOSCore's line coverage at or
# above MIN_IOS_COVERAGE, and CI runs the suite again under each sanitizer. A
# sanitizer run skips the coverage gate — the instrumented build is a second
# pass over the same tests, not a second measurement — and builds into its own
# derived-data directory, so it never reuses (or poisons) the plain build.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"
# shellcheck source=scripts/ios-lib.sh
source "$REPO_ROOT/scripts/ios-lib.sh"

# BlurtiOSCore's line-coverage floor (percent) — the engine's own bar
# (check.sh's MIN_COVERAGE). The core is the iPhone code's logic, apart from
# its UI the way BlurtEngine is apart from the Mac shell; the views in the app
# and the keyboard are measured by eye and by the probe's screenshot flows, as
# the Mac shell is by its XCUITest suite, not by this number. Raise it as
# coverage grows; never lower it to land a change.
MIN_IOS_COVERAGE=88
# Every core file counts: nothing in it needs a device. A file that ever does
# gets an exclusion here, with its reason, the way check.sh lists the engine's.
IOS_CORE="App/BlurtiOS/BlurtiOSCore/"

# A plain run measures coverage; a sanitizer run instruments for its sanitizer
# instead. Exactly one, so the array is never empty. Sanitizer runs never feed
# Periphery or `swiftlint analyze`, so skip writing an index store there.
SANITIZER="${BLURT_IOS_SANITIZER:-}"
BUILD_EXTRA_FLAGS=()
case "$SANITIZER" in
  "") TEST_FLAGS=(-enableCodeCoverage YES) ;;
  thread)
    TEST_FLAGS=(-enableThreadSanitizer YES)
    BUILD_EXTRA_FLAGS=(COMPILER_INDEX_STORE_ENABLE=NO)
    ;;
  address)
    TEST_FLAGS=(-enableAddressSanitizer YES)
    BUILD_EXTRA_FLAGS=(COMPILER_INDEX_STORE_ENABLE=NO)
    ;;
  *)
    echo "ios-test: BLURT_IOS_SANITIZER must be thread or address, not '$SANITIZER'" >&2
    exit 1
    ;;
esac
# Each Actions job already has its own runner. Use a consistent path there
# so derived data stays inside RUNNER_TEMP.
DERIVED="$IOS_DERIVED"
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  DERIVED+="${SANITIZER:+-$SANITIZER}"
fi

if [ "${BLURT_IOS_BUILD_ONLY:-0}" = "1" ]; then
  echo "building the tests for generic iOS Simulator (BLURT_IOS_BUILD_ONLY=1: no simulator, no run)"
else
  ios_require_device ios-test
  echo "testing on $NAME${SANITIZER:+ under the $SANITIZER sanitizer}"
  # Booting in the background: the build below needs no running simulator, and
  # a fresh one's first boot takes minutes. Waited for after the build.
  ios_boot_async "$UDID"
fi

ios_generate_project
STAMP="$(date +%Y%m%d-%H%M%S)"
RESULTS="$DERIVED/BlurtiOSTests-$STAMP.xcresult"
# The whole build log, kept rather than `-quiet`ed away: ios-check.sh feeds
# its compiler invocations to `swiftlint analyze`. The terminal gets it through
# xcbeautify, as check.sh's app build does; the log path is printed at the end.
BUILD_LOG="${BLURT_IOS_BUILD_LOG:-$DERIVED/BlurtiOSTests-$STAMP.log}"
mkdir -p "$(dirname "$BUILD_LOG")"
pretty_xcodebuild
# Built and run as two steps, the same flags for both, so the simulator boots
# under the build rather than ahead of it. BLURT_IOS_BUILD_ONLY=1 stops after
# the build: ios-check.sh's `analyze` step on CI, which needs the build log and
# no simulator. BlurtiOS carries only the local BlurtEngine package (no remote
# SwiftPM dependencies), so build-for-testing resolves it directly without a
# separate `-resolvePackageDependencies` pass (which had no `-destination` and
# stalled 2-4 minutes waiting on CoreSimulator while `ios_boot_async` booted).
# The build is for any simulator (IOS_SIM_BUILD), so it never waits on this one.
XCODEBUILD_ARGS=("${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOS
  -derivedDataPath "$DERIVED" "${IOS_SIM_SIGNING[@]}" "${TEST_FLAGS[@]}")
xcodebuild build-for-testing "${XCODEBUILD_ARGS[@]}" "${IOS_SIM_BUILD[@]}" \
  ${BUILD_EXTRA_FLAGS[@]+"${BUILD_EXTRA_FLAGS[@]}"} 2>&1 | tee "$BUILD_LOG" | "${PRETTY[@]}"
if [ "${BLURT_IOS_BUILD_ONLY:-0}" = "1" ]; then
  echo "build log: $BUILD_LOG"
  exit 0
fi
ios_wait_booted "$UDID"
# Pre-install the host app (with its embedded keyboard extension, lexicon and
# Core ML model) before xcodebuild starts its test-host connection timer so
# installd/lsd/pkd finish cold-boot registration ahead of launch.
APP_BUNDLE="$DERIVED/Build/Products/Debug-iphonesimulator/BlurtiOS.app"
if [ -d "$APP_BUNDLE" ]; then
  xcrun simctl install "$UDID" "$APP_BUNDLE"
fi
# Run on the one simulator we already booted: all BlurtiOSTests use Swift
# Testing, which runs non-`.serialized` suites concurrently in-process.
# `-parallel-testing-enabled NO` stops xcodebuild from cloning and cold-booting
# additional simulators on a 3-core CI runner.
# The status is held, not acted on, so a red run still prints why below.
TEST_LOG="$DERIVED/BlurtiOSTests-$STAMP-test.log"
test_status=0
xcodebuild test-without-building "${XCODEBUILD_ARGS[@]}" -destination "platform=iOS Simulator,id=$UDID" \
  -parallel-testing-enabled NO \
  -resultBundlePath "$RESULTS" \
  -collect-test-diagnostics never 2>&1 | tee "$TEST_LOG" | "${PRETTY[@]}" || test_status=$?
xcrun xcresulttool get test-results summary --path "$RESULTS" 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("ios-test:", d.get("passedTests", "?"), "passed,", d.get("failedTests", "?"), "failed,", d.get("skippedTests", 0), "skipped")
# Why each failure failed: xcbeautify prints only the test names.
for f in d.get("testFailures", []):
    print("  FAILED", f.get("testName", "?") + ":", f.get("failureText", "?"))
' || true
if [ "$test_status" -ne 0 ] && [ -s "$TEST_LOG" ]; then
  # xcbeautify hides CoreSimulator/testmanagerd launch errors when the host
  # never connects; surface those lines from the raw xcodebuild test log.
  echo "ios-test: raw xcodebuild diagnostics ($TEST_LOG):"
  grep -E 'error:|Error Domain=|FBSOpenApplication|Testing failed|Test runner|signal|timed out|Underlying Error' \
    "$TEST_LOG" | tail -n 40 || true
fi
echo "results: $RESULTS"
echo "build log: $BUILD_LOG"
[ "$test_status" -eq 0 ] || exit "$test_status"

[ -n "$SANITIZER" ] && exit 0

echo "==> coverage gate (>= ${MIN_IOS_COVERAGE}% BlurtiOSCore lines)"
# The core is static, linked into the app and the keyboard both, so its files
# can appear under either binary: each is counted once, at the better figure
# (the tests run in the app's process; the keyboard's copy is never reached).
COVERAGE="$(xcrun xccov view --report --json "$RESULTS" | python3 -c '
import json, sys
root, core = sys.argv[1], sys.argv[2]
files = {}
for target in json.load(sys.stdin)["targets"]:
    for f in target["files"]:
        path = f["path"]
        rel = path[len(root) + 1:] if path.startswith(root + "/") else path
        if not rel.startswith(core):
            continue
        best = files.get(rel, (0, 0))
        if f["coveredLines"] >= best[0]:
            files[rel] = (f["coveredLines"], f["executableLines"])
if not files:
    sys.exit("no BlurtiOSCore sources in the coverage report")
covered = sum(c for c, _ in files.values())
total = sum(t for _, t in files.values())
print(round(100 * covered / total, 2))
' "$REPO_ROOT" "$IOS_CORE")"
echo "BlurtiOSCore line coverage: ${COVERAGE}%"
if ! awk -v c="$COVERAGE" -v min="$MIN_IOS_COVERAGE" 'BEGIN{ exit (c+0 < min+0) }'; then
  echo "error: coverage ${COVERAGE}% is below the ${MIN_IOS_COVERAGE}% floor" >&2
  exit 1
fi
