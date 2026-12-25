#!/bin/bash
# The iPhone code's quality gates, in one place — what check.sh is for the Mac.
#
#   scripts/ios-check.sh
#   BLURT_SIM_DEVICE="iPhone 17" scripts/ios-check.sh
#   scripts/ios-check.sh test probe           # only the named steps (CI's split)
#
# The same bar the engine and the Mac shell meet in check.sh, applied to
# App/BlurtiOS:
#   1. BlurtiOSTests on a simulator, warnings as errors, with BlurtiOSCore's
#      line-coverage gate (ios-test.sh; the TSan and ASan passes are its
#      BLURT_IOS_SANITIZER runs, CI's ios-sanitizers job).
#   2. `swiftlint analyze` — every analyzer rule — over that build's compiler log,
#      as check.sh runs it over the Mac app's.
#   3. periphery over the iPhone project — unused declarations.
#   4. The probe's XCUITest bundle (BlurtiOSProbe), compiled: its own scheme,
#      run only by hand (the screenshot and keyboard-flow scripts), so nothing
#      else ever builds it — and it went uncompiled through a Swift 6 change.
# swift-format, `swiftlint lint` and the invariants already cover App/BlurtiOS
# from check.sh, which reads every tracked Swift file.
#
# The steps are test, analyze, probe and periphery; with no arguments all four
# run, which is what check.sh runs on a Mac with an iPhone simulator. CI runs
# the same steps across parallel jobs — ios-build (`test probe`) and ios-static
# (`analyze periphery`) — since in one job they were check.yml's long pole. Run alone, `analyze` builds the tests for its log
# (ios-test.sh with BLURT_IOS_BUILD_ONLY=1) instead of reusing the test run's.
# Like check.sh, every step reports, so one failure doesn't hide the next.
#
# `swiftlint analyze` sees the files the build actually compiled. CI's build is
# from scratch, so it sees everything; a local incremental one may not —
# delete .build/ios-sim for a full local pass, as with check.sh's app build.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"
# shellcheck source=scripts/ios-lib.sh
source "$REPO_ROOT/scripts/ios-lib.sh"

STEPS="${*:-test analyze probe periphery}"
for step in $STEPS; do
  case "$step" in
    test | analyze | probe | periphery) ;;
    *)
      echo "ios-check: unknown step '$step' (the steps are test, analyze, probe, periphery)" >&2
      exit 2
      ;;
  esac
done
# wants STEP → true when this run includes STEP.
wants() {
  case " $STEPS " in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

require_tools --hint='scripts/bootstrap.sh installs it' xcodegen
if wants analyze; then require_tools --hint='scripts/bootstrap.sh installs it' swiftlint; fi

FAILED=()
BUILD_LOG="$(mktemp -t blurt-ios-build)"
APP_LOG="$(mktemp -t blurt-ios-build-app)"
trap 'rm -f "$BUILD_LOG" "$APP_LOG"' EXIT

FRESH_INDEX=0
if wants periphery && { wants test || wants analyze; } && [ ! -d "$IOS_DERIVED/Build" ]; then
  # Reuse the upcoming clean build's index store only when DerivedData starts
  # clean; wiping Index.noindex over an existing incremental Build leaves
  # unchanged modules (e.g. BlurtDesign) unindexed for Periphery.
  rm -rf "$IOS_DERIVED/Index.noindex/DataStore"
  FRESH_INDEX=1
fi

if wants test; then
  echo "==> ios-test (BlurtiOSTests + BlurtiOSCore coverage gate)"
  BLURT_IOS_BUILD_LOG="$BUILD_LOG" "$REPO_ROOT/scripts/ios-test.sh" || FAILED+=("ios-test")
fi

if wants analyze; then
  if ! wants test; then
    echo "==> build-for-testing (BlurtiOS, for swiftlint analyze's compiler log)"
    BLURT_IOS_BUILD_ONLY=1 BLURT_IOS_BUILD_LOG="$BUILD_LOG" "$REPO_ROOT/scripts/ios-test.sh" \
      || FAILED+=("build-for-testing (BlurtiOS)")
  fi
  echo "==> swiftlint analyze (App/BlurtiOS)"
  if [ -s "$BUILD_LOG" ]; then
    # The iPhone modules' compile commands only. The build also compiles the
    # engine — for iOS, where its `#if os(macOS)` files are inactive and
    # SourceKit can't resolve them — and check.sh analyzes the engine from the
    # Mac build, where they are live.
    grep -vE -- '-module-name BlurtEngine ' "$BUILD_LOG" >"$APP_LOG" || true
    "$REPO_ROOT/scripts/swiftlint-analyze.sh" "$APP_LOG" App/BlurtiOS || FAILED+=("swiftlint analyze")
  else
    echo "error: no build log to analyze — the build above did not run" >&2
    FAILED+=("swiftlint analyze")
  fi
fi

if wants periphery; then
  echo "==> periphery (App/BlurtiOS)"
  # `--retain-public`: the engine's public API is used by the Mac app this scan
  # can't see, and the engine's own findings are excluded from the report, so
  # only the iPhone code's dead declarations are reported. BlurtiOSCore's API is
  # `package`, not public, so it is still scanned.
  #
  # Runs before `probe` so BlurtiOSProbe index units never enter the BlurtiOS
  # index store. When `test` or `analyze` just produced a complete index store
  # from a clean DerivedData under $IOS_DERIVED, scan it directly
  # (`--index-store-path` implies `--skip-build`) instead of running a second
  # full xcodebuild; incremental local runs and standalone `periphery` fall back
  # to `--clean-build`.
  INDEX_STORE="$IOS_DERIVED/Index.noindex/DataStore"
  if [ "$FRESH_INDEX" = 1 ] && [ -d "$INDEX_STORE" ]; then
    "$REPO_ROOT/scripts/periphery.sh" scan --project App/BlurtiOS/BlurtiOS.xcodeproj --schemes BlurtiOS \
      --index-store-path "$INDEX_STORE" \
      --retain-public --retain-unused-protocol-func-params \
      --report-exclude 'Sources/**' --strict --quiet || FAILED+=("periphery")
  else
    "$REPO_ROOT/scripts/periphery.sh" scan --project App/BlurtiOS/BlurtiOS.xcodeproj --schemes BlurtiOS \
      --retain-public --retain-unused-protocol-func-params --clean-build \
      --report-exclude 'Sources/**' --strict --quiet -- -disableAutomaticPackageResolution || FAILED+=("periphery")
  fi
fi

if wants probe; then
  echo "==> build-for-testing (BlurtiOSProbe)"
  # The tests' destination (IOS_SIM_BUILD: any simulator, arm64), flags and
  # derived data, so the build above is reused and only the probe's own files
  # compile. A different destination or architecture would rebuild everything.
  xcodebuild build-for-testing "${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOSProbe \
    "${IOS_SIM_BUILD[@]}" -derivedDataPath "$IOS_DERIVED" \
    "${IOS_SIM_SIGNING[@]}" -enableCodeCoverage YES -quiet || FAILED+=("build-for-testing (BlurtiOSProbe)")
fi

if [ "${#FAILED[@]}" -gt 0 ]; then
  echo "error: ${#FAILED[@]} iPhone check(s) failed:" >&2
  printf '         %s\n' "${FAILED[@]}" >&2
  exit 1
fi
echo "==> ios-check: ok"
