#!/bin/bash
# Project health check: build + test the SPM engine and the macOS app.
# Pipes xcodebuild through xcbeautify when available (brew install xcbeautify).
# Runs swiftlint / periphery / actionlint / zizmor / prettier /
# markdownlint / shellcheck / shfmt / jscpd, and ruff / mypy / pytest + coverage
# over the evals, when available.
# Swift warnings are treated as errors everywhere; engine line coverage is gated.
# The read-only checks run to completion and report together at the bottom rather
# than stopping at the first failure — see `run_check` below.
# `check.sh --portable` runs only the platform-independent subset (for Linux /
# web sandboxes with no macOS toolchain) and `check.sh --lint-only` only the
# read-only checks that precede the Swift build — see the flag parsing below.
# The whole-app integration steps (the XCUITest suite and the leak scan) take
# over the keyboard and screen, so they run on CI only; set
# BLURT_INTEGRATION_TESTS=1 to include them locally — see the gate further down.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$REPO_ROOT/App/Blurt"

# --portable: run only the platform-independent checks (actionlint / zizmor /
# prettier / markdownlint / shellcheck / shfmt / jscpd / ruff / mypy / pytest /
# release.test.sh / hooks.test.sh / gh-scripts.test.sh, plus swift-format, swiftlint lint and design-sync when the
# Linux Swift toolchain and SwiftLint are installed — the web SessionStart hook
# installs both, scripts/install-linux-swift.sh the toolchain; on Linux also the
# AssemblyAI SDK's build and check-linux-engine.sh's allowlisted engine slice and
# its tests). For Linux / web
# sandboxes where the macOS toolchain is absent. A green --portable run is NOT
# "green" in the CI sense — the engine's build, tests, sanitizers, coverage gate,
# and app build are all SKIPPED; CI on Mac stays the
# authority. Without the flag, a missing toolchain fails fast here instead of
# exploding at `swift test`.
#
# --lint-only: run every read-only check that precedes the Swift build (the
# --portable set plus swift-format, swiftlint lint, design-sync and, off CI, the
# iOS typecheck) and stop before `swift test`. Minutes rather than half an hour,
# which is the point: every red `check` run in the month before this flag existed
# was one of these checks, reported 30–39 minutes in because the full run carries
# on through the build, the tests and the UI suite before its exit trap prints
# the list. CI's `lint` job runs this so the same findings turn a PR red in
# minutes; the full `check` job still runs everything. It needs the Swift
# toolchain (design-sync runs a `swift` script), so it is a Mac mode; a green
# run says nothing about the build, the tests, swiftlint analyze or periphery.
PORTABLE=0
LINT_ONLY=0
case "${1:-}" in
  "") ;;
  --portable) PORTABLE=1 ;;
  --lint-only) LINT_ONLY=1 ;;
  --ci-macos) ;;
  *)
    echo "error: unknown argument '$1' (expected --portable, --lint-only or --ci-macos)" >&2
    exit 2
    ;;
esac

# macOS, not merely `swift`: the Linux toolchain (scripts/install-linux-swift.sh)
# has no Apple SDK, so the build, the tests and the iOS typecheck can't run there.
if [ "$PORTABLE" -eq 0 ] && { [ "$(uname -s)" != "Darwin" ] || ! command -v swift >/dev/null 2>&1; }; then
  echo "error: no macOS Swift toolchain found (Linux or web sandbox?)." >&2
  echo "       Run 'scripts/check.sh --portable' for the platform-independent subset;" >&2
  echo "       full verification happens on a Mac / CI." >&2
  exit 1
fi

# Engine line-coverage floor (percent). Raise as coverage grows.
#
# The remaining uncovered engine code is almost entirely environment-bound rather
# than untested: the live-AX-tree reads in FocusCapture (~160 lines needing
# Accessibility trust *and* a focused text field), the TCC prompts in
# PermissionsChecker, `tccutil` in SigningIdentity, `KeyInjector.activate` and the
# two `CGEvent.post` calls, and two log-only paths that need a real
# URLSessionTaskMetrics. None can run in a CI test process, so treat ~91% as the
# practical ceiling and don't chase the last points by faking the OS — the useful
# move is extracting pure logic out of a syscall wrapper so it becomes testable
# (`MicCapture+Meter`, `BrowserCatalog` / `FocusCapture.isElectronBundle`,
# `KeyInjector.cmdVEvents`), which raises this floor as a side effect.
#
# Past that point this number stops being the interesting one: it says a line ran,
# not that anything asserted its result. `scripts/mutate.sh` (opt-in, not run here)
# answers the second question.
MIN_COVERAGE=88

export OS_ACTIVITY_MODE=disable

# Fail the health check with a message. check.sh doesn't source release-lib.sh
# (it is not part of the release pipeline), so it carries its own.
die_check() {
  echo "error: $*" >&2
  exit 1
}

# Run one sanitizer pass of the engine suite ($1 = the --sanitize value, $2 = its
# scratch directory under .build), retrying once if it dies inside the compiler
# rather than in a test.
#
# A sanitizer scratch path outlives the toolchain that filled it. SwiftPM
# invalidates its own artifacts when the compiler or SDK moves; the Clang
# precompiled modules under `ModuleCache/` it leaves alone. A stale one then
# fails to deserialize, and the frontend dies with SIGSEGV inside
# `clang::ASTReader::finishPendingActions` while trying to diagnose the type it
# could no longer import (seen as `while resolving type , AVAudioRecorder?`).
# That failure is a convincing impostor: it reads as a compile error in engine
# code, yet it survives every source change, reproduces on a pristine checkout,
# and clears the moment that one directory goes away. It is also asymmetric —
# only the pass whose scratch path is poisoned fails, so the same `swift test`
# against the default `.build` passes and the crash looks like the sanitizer's
# doing. Observed 2026-08-11: `.build/tsan` was weeks older than the installed
# SDK, and `rm -rf` on its `ModuleCache` was the whole fix.
#
# Hence: drop just that path's module cache and run the pass again. Gated
# narrowly on the crash signature, because a detected data race or a failing test
# must never buy a silent second attempt at a multi-minute suite.
run_sanitizer_pass() {
  local sanitizer="$1"
  local scratch="$REPO_ROOT/.build/$2"
  local log status=0 crashed=0
  log="$(mktemp -t "check-sanitize-$sanitizer")"

  # tee, not capture-then-print: the pass takes minutes, and swallowing its
  # output until it finished would leave the run looking hung.
  swift test --sanitize="$sanitizer" --scratch-path "$scratch" \
    -Xswiftc -warnings-as-errors 2>&1 | tee "$log" || status=$?
  if [ "$status" -eq 0 ]; then
    rm -f "$log"
    return 0
  fi
  if grep -qE 'failed due to signal|Please submit a bug report' "$log"; then
    crashed=1
  fi
  rm -f "$log"
  [ "$crashed" -eq 1 ] || return "$status"

  echo "note: the $sanitizer pass crashed inside the compiler; clearing its stale"
  echo "      module cache ($scratch) and retrying once"
  find "$scratch" -type d -name ModuleCache -prune -exec rm -rf {} +
  swift test --sanitize="$sanitizer" --scratch-path "$scratch" -Xswiftc -warnings-as-errors
}

# Guard for the optional linters below: true when $1 is on PATH, otherwise emits
# the standard skip note (with install hint $2) and returns false. On CI a
# missing linter is a failure rather than a silent skip — every tool in Brewfile
# is installed by the lint job, so a missing binary means a broken runner or an
# out-of-sync workflow. On success it also cds to REPO_ROOT, because every one
# of those checks runs from the repo root — so wiring up a new tool can't forget
# either half. Use as:
#   if tool_ready prettier 'brew install prettier'; then … fi
tool_ready() {
  if command -v "$1" >/dev/null 2>&1; then
    # `|| return 1` is load-bearing: as an `if` *condition* this function runs
    # with errexit suppressed, so a failed cd would otherwise fall through to
    # `return 0` and run the linter from the wrong directory.
    cd "$REPO_ROOT" || return 1
    return 0
  fi
  if is_ci; then
    echo "error: $1 not installed in CI (${2:-}) — refusing to skip silently" >&2
    FAILED_CHECKS+=("$1 (missing in CI)")
    return 1
  fi
  # ${2:-} so a one-arg call can't abort the whole script under `set -u` — and
  # only on a machine where the tool is missing, the hardest path to notice.
  echo "note: $1 not installed; skipping (${2:-})"
  return 1
}

# The pinned installs (jscpd's node_modules, the evals' .venv) are gitignored, so
# a fresh `git worktree` has neither: jscpd then skipped with a one-line note and
# the evals ran on whatever ruff/mypy/pytest was on PATH, so a worktree's
# "green" missed what CI fails on. pinned_bin REL_BIN LOCKFILE echoes this
# checkout's REL_BIN when it exists, else the main checkout's when its LOCKFILE
# is byte-identical to ours (the same pin, so the same tool), else nothing.
# Borrowing is safe for both: jscpd is a standalone CLI, and the evals venv
# holds only tools (evals/pyproject.toml: `package = false`), so the code under
# test still comes from this checkout.
pinned_bin() {
  local rel_bin="$1" lock="$2" common main
  if [ -d "$REPO_ROOT/$rel_bin" ]; then
    echo "$REPO_ROOT/$rel_bin"
    return 0
  fi
  # --git-common-dir is the main checkout's .git from any of its worktrees.
  common="$(git -C "$REPO_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  main="$(dirname "$common")"
  if [ "$main" != "$REPO_ROOT" ] && [ -d "$main/$rel_bin" ] && cmp -s "$main/$lock" "$REPO_ROOT/$lock"; then
    echo "note: this worktree has no $rel_bin; using the main checkout's (same $lock)" >&2
    echo "$main/$rel_bin"
  fi
  return 0
}

# True when this is an automated run rather than someone's desktop — the one
# thing the whole-app integration steps below key off. GitHub Actions exports
# CI=true; other runners use CI=1 or just export it empty, and a developer who
# has CI=false in their shell means it. Anything else non-empty counts as CI,
# because failing *toward* running the gate is the safe direction.
is_ci() {
  case "${CI:-}" in
    "" | false | False | FALSE | 0) return 1 ;;
    *) return 0 ;;
  esac
}

# ---------------------------------------------------------------------------
# Independent checks report together, rather than one per red run.
#
# Everything this script runs before `swift test` is read-only and independent:
# no step's input is another step's output, so there is no ordering reason for
# the first failure to hide the rest. Under a plain `set -e` it hid all of them —
# a single pending swift-format reflow ended the run before swiftlint,
# actionlint, zizmor, prettier, markdownlint, shellcheck, shfmt, ruff and pytest
# had said anything. That is the same complaint the reordering comment further
# down makes about the build ("their findings arrived one red run at a time"),
# and reordering only fixed the half of it that was the build's fault.
#
# So: `run_check` records a failure and keeps going, and the run exits non-zero
# at the very bottom with the whole list. It is the same shape the checks already
# use internally — the dependency guard and the sound catalog each tally
# violations and report them in one pass instead of exiting at the first.
#
# It stays scoped to the read-only checks. The Swift build, the coverage gate,
# the sanitizers, the app build and the integration steps remain fail-fast,
# because there the dependency is real: a failed build leaves nothing for the
# next step to measure, and continuing would produce noise, not findings.
FAILED_CHECKS=()

# Set by the app build far below; declared here because the exit trap cleans it
# up and must not trip over an unset variable when the run ends before then.
APP_BUILD_LOG=""
APP_BUILD_DERIVED=""
CHECK_ASYNC=0
CHECK_ASYNC_DIR=""
ASYNC_LABELS=()
ASYNC_PIDS=()
ASYNC_LOGS=()
ACTIVE_PIDS=()

# Bounded concurrency for the independent read-only checks before the Swift
# build. Capped at 4 so nested parallel tools (swift-format, shellcheck) don't
# oversubscribe a runner; set BLURT_CHECK_SERIAL=1 for sequential execution.
CHECK_JOBS="${BLURT_CHECK_JOBS:-}"
if [ -z "$CHECK_JOBS" ]; then
  CHECK_JOBS="$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
  if [ "$CHECK_JOBS" -gt 4 ]; then CHECK_JOBS=4; fi
fi

# Report the tally however the run ends — normal exit, a fail-fast abort, or ^C.
# An exit trap rather than a block at the bottom of the file, because the
# fail-fast region is between the two: `swift test` failing under errexit exits
# immediately, and a summary printed at the end of the script would never run.
# That would be the worst of both designs — the source-only checks would have
# been collected and then thrown away, reporting only the build failure and
# leaving the lint findings for the next run after all.
report_failures() {
  local status=$?
  if [ -n "$APP_BUILD_LOG" ]; then
    rm -f "$APP_BUILD_LOG"
  fi
  if [ -n "$APP_BUILD_DERIVED" ]; then
    rm -rf "$APP_BUILD_DERIVED"
  fi
  if [ -n "$CHECK_ASYNC_DIR" ]; then
    rm -rf "$CHECK_ASYNC_DIR"
  fi
  if [ "${#FAILED_CHECKS[@]}" -eq 0 ]; then
    exit "$status"
  fi
  echo "" >&2
  echo "error: ${#FAILED_CHECKS[@]} independent check(s) failed:" >&2
  printf '         %s\n' "${FAILED_CHECKS[@]}" >&2
  # A recorded failure must make the run red even when everything that could
  # abort it succeeded — that is the whole point of not exiting at the first one.
  if [ "$status" -eq 0 ]; then
    exit 1
  fi
  exit "$status"
}
trap report_failures EXIT

# Reap finished PIDs from ACTIVE_PIDS and wait until a worker slot is free.
wait_for_check_slot() {
  local pid still
  while [ "${#ACTIVE_PIDS[@]}" -ge "$CHECK_JOBS" ]; do
    still=()
    for pid in "${ACTIVE_PIDS[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        still+=("$pid")
      fi
    done
    ACTIVE_PIDS=(${still[@]+"${still[@]}"})
    if [ "${#ACTIVE_PIDS[@]}" -ge "$CHECK_JOBS" ]; then
      sleep 0.05
    fi
  done
}

# Wait for every queued read-only check in submission order, printing each
# check's banner and captured output cleanly without interleaving.
drain_checks() {
  local i=0 rc
  while [ "$i" -lt "${#ASYNC_PIDS[@]}" ]; do
    rc=0
    wait "${ASYNC_PIDS[$i]}" || rc=$?
    echo "==> ${ASYNC_LABELS[$i]}"
    cat "${ASYNC_LOGS[$i]}"
    if [ "$rc" -ne 0 ]; then
      FAILED_CHECKS+=("${ASYNC_LABELS[$i]}")
      echo "error: '${ASYNC_LABELS[$i]}' failed — continuing, so the remaining independent checks still report" >&2
    fi
    i=$((i + 1))
  done
  ASYNC_LABELS=()
  ASYNC_PIDS=()
  ASYNC_LOGS=()
  ACTIVE_PIDS=()
  CHECK_ASYNC=0
}

# Run one independent check: print its banner, run it, and record a failure
# instead of aborting. Always returns 0 — a non-zero return would abort the
# script under errexit, which is the behavior this exists to replace.
#
# When CHECK_ASYNC=1 (the read-only checks block), checks run in a bounded
# parallel pool and `drain_checks` prints their output in submission order.
#
# Note that `"$@"` runs as the condition of an `if`, so errexit is suppressed for
# the whole call. A check implemented as a function therefore has to return its
# own failure explicitly; it will not die at the first failing command inside.
run_check() {
  local label="$1"
  shift
  if [ "$CHECK_ASYNC" -eq 1 ]; then
    wait_for_check_slot
    local idx="${#ASYNC_PIDS[@]}"
    local log="$CHECK_ASYNC_DIR/$idx.log"
    (
      if "$@"; then
        exit 0
      fi
      exit 1
    ) >"$log" 2>&1 &
    local pid="$!"
    ASYNC_LABELS+=("$label")
    ASYNC_PIDS+=("$pid")
    ASYNC_LOGS+=("$log")
    ACTIVE_PIDS+=("$pid")
    return 0
  fi
  echo "==> $label"
  if "$@"; then
    return 0
  fi
  FAILED_CHECKS+=("$label")
  echo "error: '$label' failed — continuing, so the remaining independent checks still report" >&2
  return 0
}

# Shared by a full local check and the macos job. Keep the build fail-fast
# even when the local source checks have already recorded findings.
run_mac_build() {
  echo "==> swift test (BlurtEngine)"
  cd "$REPO_ROOT"
  # -warnings-as-errors: a warning fails the build, so deprecations / unused code
  # can't accumulate. --enable-code-coverage feeds the coverage gate below.
  swift test --enable-code-coverage -Xswiftc -warnings-as-errors

  echo "==> coverage gate (>= ${MIN_COVERAGE}% engine lines)"
  BIN="$(swift build --show-bin-path)"
  PROFDATA="$BIN/codecov/default.profdata"
  # `BlurtPackageTests.xctest` from SwiftPM's own build system; Xcode 27's
  # SwiftPM names the bundle after the test target, `BlurtEngineTests.xctest`.
  XCTEST_BUNDLE="$(find "$BIN" -maxdepth 1 -name '*Tests.xctest' -print -quit)"
  XCTEST_BIN="$XCTEST_BUNDLE/Contents/MacOS/$(basename "$XCTEST_BUNDLE" .xctest)"
  # These must exist after `swift test --enable-code-coverage`. Previously a
  # missing one (a renamed test bundle, a coverage build that didn't happen)
  # turned the >=80% floor into a printed note and check.sh still exited 0 — the
  # gate vanished silently and CI stayed green. Fail instead.
  [ -n "$XCTEST_BUNDLE" ] || die_check "no *PackageTests.xctest found under $BIN — coverage gate cannot run"
  [ -f "$PROFDATA" ] || die_check "no coverage profile at $PROFDATA — coverage gate cannot run"
  [ -f "$XCTEST_BIN" ] || die_check "no test binary at $XCTEST_BIN — coverage gate cannot run"
  command -v python3 >/dev/null 2>&1 || die_check "python3 not found — needed to read the coverage summary"
  # Exclusions (so the figure reflects deterministically-testable engine code).
  # The patterns live in scripts/check-coverage-excludes.sh, whose portable check
  # fails a split of an excluded file nobody classified and a pattern that
  # matches nothing (#597); the reason for each one stays here:
  #  - Tests/            : test files themselves, not shipping code.
  #  - MicCapture(+Input|+Interruption).swift : the capture actor, and its
  #                        input resolution and interruption hand-off split
  #                        out for the file-length budget. It needs a real
  #                        audio device, so it can't run in CI (its integration
  #                        test, MicCaptureLevelsTests, is env-gated for the
  #                        same reason). Its pure meter math lives in
  #                        MicCapture+Meter.swift, which IS covered. Keep this
  #                        list tight — exclude only code that genuinely cannot
  #                        be exercised without hardware.
  #  - AudioRoute(Monitor).swift : the CoreAudio routing reads (AudioRoute) and the
  #                        property listeners (AudioRouteMonitor). Both answer
  #                        questions only real hardware can answer — which device
  #                        is default, whether its transport is Bluetooth, and
  #                        when the user switches output — and the listener half
  #                        can only fire on an actual route change. Same
  #                        justification as MicCapture.swift above.
  #  - AudioInputDevices.swift : the input-device enumeration and UID translation
  #                        behind the Settings microphone picker — HAL reads with
  #                        the same justification as AudioRoute.swift. The pure
  #                        selection/fallback rules it serves (MicDeviceSelection,
  #                        MicDeviceStore) stay covered.
  #  - CaptureSessionRecorder.swift : the AVCaptureSession recorder — building a
  #                        session around a real device input and running it is
  #                        hardware through and through, and it needs mic
  #                        authorization on top. Trying to cover its predecessor
  #                        in CI didn't merely fail, it deadlocked the whole test
  #                        run: the route-activation call blocked its thread
  #                        instead of suspending, so concurrent attempts drained
  #                        the cooperative pool. Its live suites ride the env gate
  #                        (MicCaptureLevelsTests, AudioInputDevicesTests). The
  #                        transport and liveness *policy* it serves stays
  #                        covered, in AudioTransport and MicLiveness. Its
  #                        +Interruption half is the notification observers
  #                        only; the watchdog they feed (report once, stall
  #                        tick, timer) is CaptureInterruption+Watchdog.swift,
  #                        which IS covered.
  #  - StreamingPCMPlayer.swift : the read-aloud playback renderer, an AV shell
  #                        only. It plays only through a real output device,
  #                        and its clock doesn't advance without one. Same justification as MicCapture:
  #                        the timing policy it serves stays covered, in
  #                        PCMSchedule, and SelectionSpeaker's stop/drain/error
  #                        handling is covered through the PCMSink seam.
  #  - SystemAudioRecorder.swift : the Record button's Core Audio half — a process
  #                        tap, an aggregate device around the default input, and
  #                        its IOProc. Only real hardware (and the System Audio
  #                        Recording grant) can create them. Same justification as
  #                        CaptureSessionRecorder. The mix, the 16 kHz conversion
  #                        and the file and PCM output live in MixWriter.swift,
  #                        which IS covered.
  #  - Command/SystemVoiceCommandPerformer*.swift and WindowArrangement.swift : the Control Your Mac
  #                        key's system shell — launching and raising other apps,
  #                        Accessibility reads and presses against a live target
  #                        process, and synthesized clicks. It needs Accessibility
  #                        trust and a real app to act on, and run under `swift
  #                        test` it would click and type into the machine. Same
  #                        justification as AudioRoute. A pattern, not a list: a
  #                        new shell extension needs no edit here, and anything
  #                        named otherwise is counted. The policy the shell serves
  #                        — the step parse, name matching, the snapshot walk and
  #                        its role and label rules, visibility, the click point,
  #                        window layout, the destructive guard, the key chords,
  #                        and when a press falls back to a click or a focus
  #                        selects — lives in VoiceCommandStep, NameMatch,
  #                        ScreenContext, ScreenRead, WindowLayout,
  #                        VoiceCommandKeys and ElementActions, which ARE
  #                        covered — ScreenRead against real apps' recorded
  #                        trees (Tests/ScreenTrees). The shell itself
  #                        runs against a fixture app in LivePerformerTests
  #                        (BLURT_LIVE_AX_TESTS=1).
  #  - Accessibility/AXRead+Node.swift : that shell's batched element reads
  #                        (`AXRead.Node`), moved out of it into the engine's one
  #                        Accessibility read layer so the focus capture shares
  #                        its casts and primitive. Same justification: every
  #                        line is a round trip to a live target process. The
  #                        checked casts it decodes through (AXRead.swift) ARE
  #                        covered.
  #  - MeetingMicProbe.swift : the microphone-user probe — Core Audio process
  #                        objects, which only a real machine has. Same
  #                        justification as AudioInputDevices. The policy that
  #                        turns its answer into start and stop (MeetingAutoRecord)
  #                        IS covered.
  COVERAGE="$(xcrun llvm-cov export -summary-only -instr-profile "$PROFDATA" "$XCTEST_BIN" \
    -ignore-filename-regex="$(bash scripts/check-coverage-excludes.sh --regex)" \
    | python3 -c 'import sys,json; print(round(json.load(sys.stdin)["data"][0]["totals"]["lines"]["percent"],2))')"
  echo "engine line coverage: ${COVERAGE}%"
  if ! awk -v c="$COVERAGE" -v min="$MIN_COVERAGE" 'BEGIN{ exit (c+0 < min+0) }'; then
    echo "error: coverage ${COVERAGE}% is below the ${MIN_COVERAGE}% floor"
    exit 1
  fi

  echo "==> swift test --sanitize=thread (data-race detection)"
  # ThreadSanitizer instruments the build and flags unsynchronized access to
  # shared mutable state at runtime — catching data races regardless of test
  # ordering (e.g. an unguarded global touched by parallel tests). Runs the
  # suite a second time against a TSan-instrumented build.
  #
  # Each sanitizer gets its own --scratch-path: the three passes compile with
  # different swiftc flags, so sharing the default .build makes every pass
  # invalidate the previous one's artifacts (and leaves .build poisoned for the
  # next run's plain pass). Separate paths keep three warm incremental caches —
  # and `run_sanitizer_pass` handles the one way a long-lived one goes bad.
  run_sanitizer_pass thread tsan

  echo "==> swift test --sanitize=address (memory-safety detection)"
  # AddressSanitizer catches use-after-free, buffer overflows, and other memory
  # corruption at runtime. (LeakSanitizer is unsupported on Darwin, so this does
  # NOT find retain-cycle leaks — those are covered by the weak-reference
  # assertions in MemoryLeakTests.swift.)
  run_sanitizer_pass address asan

  # The app build, by scripts/mac-static.sh (its `build` step, which generates
  # the project from App/Blurt/project.yml — it isn't committed — and says how
  # and why it is signed as it is). Its raw log is kept in $APP_BUILD_LOG for
  # `swiftlint analyze` below; when running locally, its DerivedData is kept in
  # $APP_BUILD_DERIVED so Periphery reuses the index store without rebuilding.
  # Under --ci-macos, mac-static runs analyze and Periphery on its own runner,
  # so index-store generation is skipped here.
  APP_BUILD_LOG="$(mktemp -t blurt-build)"
  if [ "${CI_MACOS_ONLY:-0}" -eq 1 ]; then
    BLURT_MAC_NO_INDEX=1 BLURT_MAC_BUILD_LOG="$APP_BUILD_LOG" "$REPO_ROOT/scripts/mac-static.sh" build
  else
    APP_BUILD_DERIVED="$(mktemp -d "${TMPDIR:-/tmp}/blurt-mac-dd.XXXXXX")"
    BLURT_MAC_DERIVED_DATA="$APP_BUILD_DERIVED" BLURT_MAC_BUILD_LOG="$APP_BUILD_LOG" "$REPO_ROOT/scripts/mac-static.sh" build
  fi
}

# check.yml requires the other jobs separately. Refuse this partial mode on
# a developer machine or in the release workflow.
if [ "${1:-}" = --ci-macos ]; then
  if ! is_ci || [ "${GITHUB_JOB:-}" != macos ]; then
    die_check "--ci-macos is only for check.yml's macos job"
  fi
  CI_MACOS_ONLY=1
  run_mac_build
  echo "==> ok (Mac build and engine tests only)"
  exit 0
fi

if [ "${BLURT_CHECK_SERIAL:-0}" != "1" ] && [ "$CHECK_JOBS" -gt 1 ]; then
  CHECK_ASYNC_DIR="$(mktemp -d "${TMPDIR:-/tmp}/blurt-checks.XXXXXX")"
  CHECK_ASYNC=1
fi

# External-dependencies guard. The engine is dependency-free by rule. Each app
# carries the local BlurtEngine package plus the remote packages allowlisted for
# *that* spec below — Sparkle, the Mac app's updater (ARCHITECTURE.md → Updates);
# KeyboardKit, the iPhone keyboard's engine, and LicenseKit, KeyboardKit's own
# dependency pinned beside it (App/BlurtiOS/README.md → Dependencies) — each pinned with `exactVersion:` on the line after its url.
# A third-party dependency is the single biggest supply-chain risk, so fail the
# moment any other one is declared, in any other spec, under a `github:`
# shorthand, or with any version key that can float. Extend BlurtEngine rather
# than adding a package. Pure text parsing, so it runs in both full and
# --portable modes and fails fast before the expensive steps.
#
# One `spec|url` per entry: the Mac app must not grow KeyboardKit and the iPhone
# app must not grow Sparkle without a reviewed edit to this list.
ALLOWED_APP_PACKAGES=(
  "App/Blurt/project.yml|https://github.com/sparkle-project/Sparkle"
)
check_no_external_deps() {
  cd "$REPO_ROOT" || return 1
  local violation=0

  # Engine: any SPM package dependency (.package(...)) is disallowed outright.
  if grep -nE '\.package\(' Package.swift >/dev/null 2>&1; then
    echo "error: Package.swift declares an SPM dependency — the engine must stay dependency-free:" >&2
    grep -nE '\.package\(' Package.swift >&2
    violation=1
  fi

  # Apps: the local BlurtEngine (path:) package plus the remote packages
  # allowlisted for the spec. A remote package is declared with a url:/github:
  # key inside project.yml's `packages:` block, so extract that block and reject
  # any such key that isn't exactly an allowlisted URL for this spec. A github:
  # shorthand is rejected outright, so the allowlist has one spelling to match.
  #
  # Every App/*/project.yml, not just the mac app's: the iOS app carries its own
  # spec with its own `packages:` block, and a guard that names one file is a
  # guard the next app walks around without anyone noticing.
  local spec spec_path app_packages remote allowed_re entry floating unpinned
  for spec in "$REPO_ROOT"/App/*/project.yml; do
    spec_path="${spec#"$REPO_ROOT"/}"
    app_packages="$(awk '/^packages:/{f=1;next} /^[^[:space:]]/{f=0} f' "$spec")"

    # The url: lines this spec may carry, as one alternation; `^$` seeds it and
    # can never match a `grep -n` line, so a spec with no entry allows nothing.
    allowed_re='^$'
    for entry in "${ALLOWED_APP_PACKAGES[@]}"; do
      [ "${entry%%|*}" = "$spec_path" ] || continue
      allowed_re="$allowed_re|^[0-9]+:[[:space:]]*url:[[:space:]]*${entry#*|}[[:space:]]*\$"
    done
    allowed_re="${allowed_re//./\\.}"
    remote="$(printf '%s\n' "$app_packages" | grep -nE '(^|[[:space:]])(url|github):' \
      | grep -vE "$allowed_re" || true)"
    if [ -n "$remote" ]; then
      echo "error: $spec_path declares a remote SPM package not on its allowlist (check.sh ALLOWED_APP_PACKAGES):" >&2
      printf '%s\n' "$remote" >&2
      violation=1
    fi

    # A float: every version key but exactVersion (XcodeGen's `version:` alias
    # included, so the pin has one spelling).
    floating="$(printf '%s\n' "$app_packages" \
      | grep -nE '^[[:space:]]+(version|majorVersion|minorVersion|minVersion|maxVersion|from|branch|revision):' || true)"
    if [ -n "$floating" ]; then
      echo "error: $spec_path pins a remote package with something other than exactVersion:" >&2
      printf '%s\n' "$floating" >&2
      violation=1
    fi

    # Every url: is followed, on the very next line, by exactVersion: x.y.z.
    unpinned="$(printf '%s\n' "$app_packages" | awk '
      /^[[:space:]]+url:/ {
        u = $0
        if ((getline nxt) <= 0 || nxt !~ /^[[:space:]]+exactVersion:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+[[:space:]]*$/) print u
      }')"
    if [ -n "$unpinned" ]; then
      echo "error: $spec_path has a remote package without 'exactVersion: x.y.z' on the line after its url:" >&2
      printf '%s\n' "$unpinned" >&2
      violation=1
    fi
  done

  [ "$violation" -eq 0 ] || return 1
  echo "no unexpected dependencies (engine and iOS app dependency-free; Mac app carries BlurtEngine plus Sparkle, exactly pinned)"
}
run_check "no-external-dependencies guard" check_no_external_deps

# The pins above name versions, and a version is a tag its owner can move.
# tools/swift-pins holds the lockfile no generated project can: the commit each
# tag pointed at when the pin was reviewed. This holds the three statements of a
# pin together (project.yml, that manifest, its Package.resolved); the scripts
# that resolve packages compare what Xcode fetched to it. JSON and text only.
check_package_pins() {
  bash "$REPO_ROOT/scripts/check-package-pins.sh" --self-test >/dev/null || return 1
  bash "$REPO_ROOT/scripts/check-package-pins.sh"
}
run_check "package pins lockfile (tools/swift-pins)" check_package_pins

# Whether this run builds the iPhone app for real (scripts/ios-check.sh, near
# the end): off CI — there the ios-build job runs the same script, and running
# it here too would double the macos-26 bill — and only with an iPhone simulator
# on the runtime this Xcode's SDK builds for (an older one is refused at the
# destination). The list is read into a variable before it is searched: piped
# into `grep -q` under pipefail, an early match could leave simctl writing into
# a closed pipe and read as "no runtime".
IOS_GATES=0
if [ "$PORTABLE" -eq 0 ] && [ "$LINT_ONLY" -eq 0 ] && ! is_ci; then
  IOS_SDK_VERSION="$(xcrun --sdk iphonesimulator --show-sdk-version 2>/dev/null || true)"
  IOS_RUNTIMES="$(xcrun simctl list runtimes available 2>/dev/null || true)"
  if [ -n "$IOS_SDK_VERSION" ] && grep -q "^iOS $IOS_SDK_VERSION " <<<"$IOS_RUNTIMES"; then
    IOS_GATES=1
  fi
fi

# The iPhone targets, typechecked against the Mac Catalyst frameworks — the
# closest thing to an iOS SDK a Mac without Xcode has (scripts/ios-typecheck.sh
# explains). Not when ios-check.sh builds them for real below, nor on CI, where
# the ios-build job does: either real build catches all this does, and on CI it
# was a minute of the critical-path job spent repeating it. Skipped, not failed,
# where those frameworks are absent.
if [ "$IOS_GATES" -eq 1 ]; then
  echo "==> ios-typecheck skipped: ios-check builds App/BlurtiOS for real below"
elif is_ci; then
  echo "==> ios-typecheck skipped: CI's ios-build job builds App/BlurtiOS for real"
elif [ -d "$(xcrun --show-sdk-path 2>/dev/null)/System/iOSSupport/System/Library/Frameworks/UIKit.framework" ]; then
  run_check "ios-typecheck (App/BlurtiOS, Mac Catalyst stand-in)" "$REPO_ROOT/scripts/ios-typecheck.sh"
else
  echo "==> ios-typecheck skipped: no Mac Catalyst frameworks in the selected SDK"
fi

# Ignore rules must not shadow tracked files. A .gitignore pattern only suppresses
# files that are *untracked* — one that also matches something already committed
# leaves it tracked but invisible to `git status`, so later edits to it stop
# showing up and quietly never get committed. That is the one way this file can be
# wrong and not announce itself, and the broad globs it carries (`*.log`,
# `results*.json`) are exactly the kind that drift into a collision. Pure git
# plumbing, so it runs in --portable too.
check_ignore_rules() {
  local shadowed
  shadowed="$(git ls-files --ignored --exclude-standard --cached)"
  if [ -n "$shadowed" ]; then
    echo "error: these tracked files match an ignore rule, so git status will not report changes to them:" >&2
    printf '%s\n' "$shadowed" >&2
    echo "       narrow the pattern in .gitignore, or 'git rm --cached' the file if it should not be tracked." >&2
    return 1
  fi
  echo "no tracked file is shadowed by an ignore rule"
}
run_check "ignore rules don't shadow tracked files" check_ignore_rules

# Sound-catalog integrity. `SoundPackCatalog.swift` and the cue audio are both
# emitted by scripts/generate-sounds.swift into the app target, but as source and
# as resources — so a partial regeneration or commit can still leave them
# disagreeing. Nothing at runtime notices: `SoundPack.startFileName` names a
# stem, `Bundle.main.url(forResource:)` returns nil for it, and the cue play is a
# silent no-op, so the user picks that voice and simply hears nothing. Unit tests
# can't cover it either — the engine ships neither the voices nor the audio (see
# `SoundPackCatalog`), and the app target has no unit-test bundle, so the two
# halves only meet here. Pure text/filesystem, so it runs in --portable too.
check_sound_catalog() {
  local catalog="$APP_DIR/Blurt/SoundPackCatalog.swift"
  local sounds_dir="$APP_DIR/Blurt/Resources/Sounds"
  local violation=0
  local catalog_ids duplicate_ids expected_sounds actual_sounds missing_sounds orphan_sounds
  local default_voice_id

  catalog_ids="$(sed -n 's/.*SoundPack(id: "\([^"]*\)".*/\1/p' "$catalog" | sort)"
  # A broken id extraction is reported like any other failure rather than via
  # die_check: nothing above this line is fail-fast any more, and one check
  # aborting the run would take the rest of the source-only block with it.
  if [ -z "$catalog_ids" ]; then
    echo "error: parsed no SoundPack ids from $catalog — the id extraction broke" >&2
    return 1
  fi

  duplicate_ids="$(printf '%s\n' "$catalog_ids" | uniq -d)"
  if [ -n "$duplicate_ids" ]; then
    echo "error: duplicate SoundPack ids in the catalog (find(id:) returns only the first," >&2
    echo "       and the picker would list the same voice twice):" >&2
    printf '%s\n' "$duplicate_ids" | sed 's/^/  /' >&2
    violation=1
  fi

  # `none` belongs to SoundPack.silent, which `SoundPackCatalog` keeps reachable
  # whatever it is handed — so an entry claiming that id loses its own slot and
  # ships two unreachable cue files rather than costing the user "no sound".
  # Still a generator bug: it means a voice silently vanished from the picker.
  if grep -qx 'none' <<<"$catalog_ids"; then
    echo "error: a catalog entry uses the reserved id 'none' — SoundPack.silent wins the" >&2
    echo "       lookup, so that voice is unreachable and its two cues ship for nothing" >&2
    violation=1
  fi

  # The default voice is the app's to name now that the catalog is host-supplied
  # (`SoundPackCatalog(voices:defaultVoiceID:)`), and a default naming no voice
  # falls back to `.none` — i.e. a fresh install would ship with the cues off,
  # which reads as "the chimes are broken" rather than as a bad id.
  default_voice_id="$(sed -n 's/.*defaultVoiceID: "\([^"]*\)".*/\1/p' "$catalog" | head -1)"
  if [ -z "$default_voice_id" ]; then
    echo "error: no defaultVoiceID found in $catalog — the catalog names no default voice" >&2
    violation=1
  elif ! grep -qx -- "$default_voice_id" <<<"$catalog_ids"; then
    echo "error: defaultVoiceID '$default_voice_id' names no voice in the catalog —" >&2
    echo "       a fresh install would resolve to SoundPack.silent and play no cues" >&2
    violation=1
  fi

  # Every voice needs both cues (`<id>-start.m4a` / `<id>-stop.m4a`), and every
  # shipped file needs a voice — an orphan is dead weight in the app bundle and a
  # sign the catalog lost an entry.
  # `sort -u` so a duplicate id (already reported above) can't also fake a missing
  # file here — `comm` mismatches on a repeated line and would name a file that
  # exists, sending the reader after the wrong problem.
  expected_sounds="$(printf '%s\n' "$catalog_ids" | sed -e 's/$/-start.m4a/' -e 'p' -e 's/-start\.m4a$/-stop.m4a/' | sort -u)"
  actual_sounds="$(find "$sounds_dir" -maxdepth 1 -name '*.m4a' | sed 's|.*/||' | sort -u)"

  missing_sounds="$(comm -23 <(printf '%s\n' "$expected_sounds") <(printf '%s\n' "$actual_sounds"))"
  if [ -n "$missing_sounds" ]; then
    echo "error: catalog voices with no cue audio in $sounds_dir (they would play silently):" >&2
    printf '%s\n' "$missing_sounds" | sed 's/^/  /' >&2
    violation=1
  fi

  orphan_sounds="$(comm -13 <(printf '%s\n' "$expected_sounds") <(printf '%s\n' "$actual_sounds"))"
  if [ -n "$orphan_sounds" ]; then
    echo "error: cue audio in $sounds_dir with no catalog voice (unreachable, and shipped anyway):" >&2
    printf '%s\n' "$orphan_sounds" | sed 's/^/  /' >&2
    violation=1
  fi

  [ "$violation" -eq 0 ] || return 1
  echo "$(printf '%s\n' "$catalog_ids" | wc -l | tr -d ' ') voices, each with both cues, no orphans"
}
run_check "sound catalog integrity" check_sound_catalog

# Saved-data samples stay frozen. Each `Tests/SavedData/v*/` folder is what that
# release left on a user's disk — settings, history, the dictation log — and the
# engine tests read it through today's code (`SavedSettingsFixtureTests`,
# `SavedHistoryFixtureTests`). Editing a sample to suit a new format turns that
# test green by forgetting the users it was there for, so every file is pinned by
# `Tests/SavedData/SHA256SUMS`. A new format goes in `next/`, the one open folder,
# which scripts/release-bump.sh freezes under the version it ships in. Pure text,
# so it runs in --portable too.
check_saved_data_frozen() {
  local dir="$REPO_ROOT/Tests/SavedData"
  local sums="$dir/SHA256SUMS"
  local on_disk listed unlisted
  if [ ! -f "$sums" ]; then
    echo "error: $sums is missing — it pins every released saved-data sample" >&2
    return 1
  fi
  # Tracked and untracked-but-not-ignored, so a new folder counts before its
  # commit and a Finder .DS_Store never does.
  on_disk="$(git -C "$REPO_ROOT" ls-files --cached --others --exclude-standard -- 'Tests/SavedData/v*' \
    | sed 's|^Tests/SavedData/||' | LC_ALL=C sort)"
  listed="$(sed -E 's/^[0-9a-f]+ [ *]//' "$sums" | LC_ALL=C sort)"
  unlisted="$(comm -23 <(printf '%s\n' "$on_disk") <(printf '%s\n' "$listed"))"
  if [ -n "$unlisted" ]; then
    echo "error: released samples missing from Tests/SavedData/SHA256SUMS:" >&2
    printf '%s\n' "$unlisted" | sed 's/^/  /' >&2
    echo "       a new format belongs in Tests/SavedData/next/ (release-bump.sh freezes it)" >&2
    return 1
  fi
  if ! (cd "$dir" && shasum -a 256 -c --quiet SHA256SUMS >&2); then
    echo "error: a released saved-data sample changed or went missing. They are frozen:" >&2
    echo "       restore it, and put the new format in Tests/SavedData/next/ instead" >&2
    echo "       (Tests/SavedData/README.md)" >&2
    return 1
  fi
  echo "$(printf '%s\n' "$listed" | wc -l | tr -d ' ') released samples unchanged"
}
run_check "saved-data samples frozen (Tests/SavedData)" check_saved_data_frozen

# Tracked-file size cap. Git keeps every version of a file forever, so one
# committed DMG, .xcresult, screen recording or full-size screenshot costs every
# future clone its size, and removing it later doesn't help — only a history
# rewrite does. Fail on any tracked file over the cap unless it is listed below
# with the reason it has to live in git. Sizes are the index's blobs (what gets
# committed), read in one `git cat-file --batch-check` pass, so there is no
# BSD/GNU `stat` split. Pure git plumbing, so it runs in --portable too.
#
# An entry whose file is gone or back under the cap is reported as stale, so the
# list can't grow exemptions nothing needs any more. Shrink an image (e.g.
# `pngquant`, or a smaller export) before adding it here.
MAX_TRACKED_FILE_BYTES=512000
ALLOWED_LARGE_FILES=(
  # Source artwork for the wordmark in the app icon bundle (Icon Composer).
  "Design/brand/AppIcon.icon/Assets/blurt-wordmark.png"
  # The keyboard must predict offline on first use, even without Full Access:
  # the model's weights, its word pieces, and the list of real words it corrects towards.
  "App/BlurtiOS/BlurtKeyboard/NextWord/nextpiece.mlmodelc/weights/weight.bin"
  "App/BlurtiOS/BlurtKeyboard/NextWord/tokenizer.json"
  "App/BlurtiOS/BlurtKeyboard/NextWord/lexicon.txt"
  # The README's hero image.
  ".github/images/blurt.png"
)
check_tracked_file_sizes() {
  local sizes oversized="" stale="" path size allowed violation=0
  sizes="$(git ls-files -s | awk -F '\t' '{ split($1, f, " "); print f[2] " " $2 }' \
    | git cat-file --batch-check='%(objectsize) %(rest)')"

  while read -r size path; do
    [ "$size" -gt "$MAX_TRACKED_FILE_BYTES" ] || continue
    for allowed in "${ALLOWED_LARGE_FILES[@]}"; do
      [ "$path" = "$allowed" ] && continue 2
    done
    oversized+="  $path ($size bytes)"$'\n'
  done <<<"$sizes"

  for allowed in "${ALLOWED_LARGE_FILES[@]}"; do
    size="$(printf '%s\n' "$sizes" | awk -v p="$allowed" '{ s = $1; sub(/^[0-9]+ /, ""); if ($0 == p) print s }')"
    if [ -z "$size" ] || [ "$size" -le "$MAX_TRACKED_FILE_BYTES" ]; then
      stale+="  $allowed"$'\n'
    fi
  done

  if [ -n "$oversized" ]; then
    echo "error: tracked files over $MAX_TRACKED_FILE_BYTES bytes (git keeps them in every clone forever):" >&2
    printf '%s' "$oversized" >&2
    echo "       shrink or drop the file, or add it to ALLOWED_LARGE_FILES in scripts/check.sh with the reason it must be in git." >&2
    violation=1
  fi
  if [ -n "$stale" ]; then
    echo "error: ALLOWED_LARGE_FILES entries that are untracked or under the cap now (remove them from scripts/check.sh):" >&2
    printf '%s' "$stale" >&2
    violation=1
  fi
  [ "$violation" -eq 0 ] || return 1
  echo "no tracked file over $MAX_TRACKED_FILE_BYTES bytes outside the ${#ALLOWED_LARGE_FILES[@]} allowlisted"
}
run_check "tracked file sizes" check_tracked_file_sizes

cd "$REPO_ROOT"

# A gate with its own --self-test, run first: a rule that stopped matching is
# indistinguishable from a clean tree.
self_tested() {
  bash "$1" --self-test >/dev/null || return 1
  bash "$1"
}

# Shell portability. scripts/ and .claude/hooks/ run against BSD userland on a Mac
# and CI, and GNU userland in a Linux / web sandbox; shellcheck reads both as
# correct shell, so a GNU-only idiom is written green and ships red (PR #116, a
# BSD-sed invocation). Pure text, so it runs in --portable — which is exactly
# where the divergence gets introduced. --self-test first, because a pattern that
# stops matching is indistinguishable from a clean tree.
run_check "shell portability (GNU-only idioms)" self_tested scripts/check-portability.sh

# Settled decisions (AGENTS.md). The table there is prose, and prose is enforced
# only for as long as a reviewer remembers it; check-invariants.sh carries the
# subset a regex can decide — AVAudioEngine capture, a streaming or on-device
# path, a client-side cleanup pass, `LSUIElement`, a keystroke-typing injector,
# the production Keychain in tests. Same shape as check-portability.sh above
# (rules table, per-rule probe, escape hatch), and same reason for the --self-test
# first: a rule that stopped matching looks exactly like a tree that stayed clean.
run_check "settled decisions (AGENTS.md invariants)" self_tested scripts/check-invariants.sh

# SwiftLint's file_length and type_body_length, counted without SwiftLint: the
# most common reason a PR needed another CI run (#358, #363, #364, #368, #378,
# #380), and a line count needs no toolchain, so --portable too. It also notes
# files near a limit, where a parallel PR growing the same file tips the merge.
run_check "swift size budgets (file_length, type_body_length)" self_tested scripts/check-swift-size.sh

# Tests that wait on real time: the flakes behind #353, #357, #370, #379, #380,
# #396, #399–#401, which mostly failed other PRs. Every fixed sleep or real clock
# in a test carries a `// wall-clock-ok: <reason>`; an unmarked one fails. Pure text.
run_check "wall-clock waits in tests say why" self_tested scripts/check-test-clock.sh

# The opt-in SwiftLint and swift-format rules a text match can see — modifier_order,
# no_empty_block, NoBlockComments, catch-where spacing — each of which cost a PR a
# CI run after #392 enabled every rule (#414, #422, #425). Pure text, so --portable.
run_check "swift lint-lite (rules swiftlint/swift-format fail CI on)" self_tested scripts/check-swift-lint-lite.sh

# Lint and dead-code suppression hygiene: no blanket disables, every disable/ignore
# carries a reason, and block disables are closed. Pure text, so --portable.
run_check "lint and dead-code suppression hygiene" self_tested scripts/check-suppressions.sh

# The coverage gate's hardware-only exclusions still fit the tree: a split of an
# excluded file (`MicCapture+Interruption.swift`) is excluded too or named as
# covered, and no pattern has gone stale. The gate itself needs a Mac; this list
# check doesn't, so it runs in --portable where the split is made (#570, #597).
run_check "coverage exclusions classify every split" self_tested scripts/check-coverage-excludes.sh

# The design's one source (App/BlurtiOS/Design/tokens.json) and everything
# generated from it — BlurtDesign/DesignTokens.swift (the Mac app compiles it too),
# DESIGN.md's token tables, both apps' colour sets — must agree, and the keyboard's views must carry no
# design literal that belongs in the tokens. scripts/design-sync.sh --check
# regenerates into .build/ and diffs. It runs scripts/design-tokens.swift as a `swift` script —
# plain Foundation, so the Linux toolchain runs it too — which --portable mode does without only
# when no `swift` is installed.
if [ "$PORTABLE" -eq 0 ] || command -v swift >/dev/null 2>&1; then
  run_check "Swift persistence, aggregate type size and lifecycle writers" bash scripts/check-swift-design.sh
  run_check "design tokens in sync (scripts/design-sync.sh --check)" bash scripts/design-sync.sh --check
else
  echo "==> Swift design checks and design-sync.sh --check skipped in portable mode (needs swift; scripts/install-linux-swift.sh)"
fi

# The AssemblyAI SDK compiles on Linux (#569): its `os` and CryptoKit uses are
# behind `#if canImport`, with a no-op `Logger` (Logger+Portable.swift) where
# there is no `os`. So a web sandbox sees the SDK's type errors — actor
# isolation, Sendable, strict memory safety, import visibility — before a push
# rather than ~21 minutes into CI. Linux only: on a Mac the full run builds it
# anyway. A cold build is seconds. The engine imports AVFoundation, so the whole of
# it stays CI's — but the slice of it that doesn't (#596): check-linux-engine.sh
# builds an allowlist of SDK-free engine files and their tests as a generated package
# under the real `strictSettings`, then runs the tests. A full build, not a typecheck,
# because SIL diagnostics (a `Mutex` in a capture list, #578) come after type checking.
# ~15 s cold, about a second warm (its build cache sits outside the repo).
if [ "$PORTABLE" -eq 1 ] && [ "$(uname -s)" != "Darwin" ] && command -v swift >/dev/null 2>&1; then
  run_check "AssemblyAI SDK compiles on Linux (swift build --target AssemblyAI)" \
    swift build --target AssemblyAI
  run_check "BlurtEngine allowlist builds and tests on Linux (check-linux-engine.sh)" \
    self_tested scripts/check-linux-engine.sh
fi

# Mutation-testing target list. The full run stays out of this script (minutes, and
# survivors need judgement — see mutate.sh's header), but that also meant nothing
# noticed when #186 renamed ConversationContext.swift out from under its default
# targets: the script was dead for weeks until someone next ran it by hand. `--list`
# validates every target and enumerates the mutants without building or testing,
# so it is cheap enough for every run. Pure text + python, so --portable too.
# Both suites: the iPhone list (`--suite ios`) rots the same way.
check_mutation_targets() {
  bash scripts/mutate.sh --list >/dev/null && bash scripts/mutate.sh --suite ios --list >/dev/null
}
run_check "mutation targets exist (mutate.sh --list)" check_mutation_targets

# ---------------------------------------------------------------------------
# Source-only checks run BEFORE the Swift build below, not after it.
#
# They cost seconds and need no toolchain state, while the block that follows
# costs ten-plus minutes (engine tests, two sanitizer passes, the app build, and
# on CI the UI suite and leak scan). Ordered the other way round — as this script
# was until the rework audit of this repo's closed PRs — a compile error meant these
# were never reached, so their findings arrived one red run at a time. PR #80's
# own commit message records the cost: "the three SwiftLint violations behind the
# earlier failures".
#
# A green run does exactly the same total work in either order. What moves is
# when a *red* run tells you, and how much it tells you at once. `run_check`
# above is the other half of that same argument, applied within this block
# instead of across it: ordering stopped the build from hiding these, and
# aggregation stops them from hiding each other.
#
# The two Swift checks that genuinely need the build stay behind it:
# `swiftlint analyze` reads the compiler log the app build captures, and periphery
# runs its own xcodebuild + index.
# ---------------------------------------------------------------------------

# Apple's swift-format (bundled with Xcode 16+) is the project's FORMATTING
# authority. --strict makes any pending formatting a non-zero exit so this
# check fails if someone forgot to run swift-format on their diff.
# Lint every tracked .swift file (git ls-files) so a new source directory is
# picked up automatically rather than silently skipped by a stale path list.
# On a Mac it runs via xcrun; a bare swift-format on PATH (e.g. a Linux build)
# works too (swift-format-lib.sh picks). A missing swift-format is a skip-note,
# matching the other optional tools; on a Mac with full Xcode — what the rest of
# this script needs anyway — the toolchain always has one, so it still runs.
cd "$REPO_ROOT"
# shellcheck source=scripts/swift-format-lib.sh
source "$REPO_ROOT/scripts/swift-format-lib.sh"
check_swift_format() {
  git ls-files -z -- '*.swift' \
    | xargs -0 "${SWIFT_FORMAT[@]}" lint --strict --parallel
}
if [ "${#SWIFT_FORMAT[@]}" -gt 0 ]; then
  run_check "swift-format" check_swift_format
elif is_ci; then
  echo "error: swift-format not installed in CI — refusing to skip silently" >&2
  FAILED_CHECKS+=("swift-format (missing in CI)")
else
  echo "note: swift-format not installed; skipping (Swift formatting is checked on CI)"
fi

SWIFTLINT_READY=0
if tool_ready swiftlint 'brew install swiftlint'; then
  SWIFTLINT_READY=1
  # Covers what swift-format can't: correctness smells and complexity limits
  # (config in the sibling .swiftlint.yml). --strict promotes warnings to
  # failures, so any lint violation fails the build — keep the tree lint-clean.
  run_check "swiftlint" swiftlint lint --strict --quiet
fi

if tool_ready actionlint 'brew install actionlint'; then
  # Auto-discovers .github/workflows, so no file list. It also pipes each `run:`
  # block through shellcheck when shellcheck is on PATH (it is, via the Brewfile),
  # which is what lint-checks the inline bash in check.yml and release.yml.
  run_check "actionlint" actionlint
fi

if tool_ready zizmor 'brew install zizmor'; then
  # The security half of workflow lint, where actionlint is the correctness half:
  # template-injection sinks in `run:` blocks, overbroad `permissions:`, unpinned
  # action refs, credential-persistence hazards. It earns its place here because
  # release.yml hands a Developer ID signing key to a runner — the one workflow in
  # this repo where a scripting mistake costs more than a red build.
  #
  # Default persona on purpose. --persona=pedantic additionally wants a comment on
  # every `permissions:` key and flags workflow-level grants that could be
  # job-scoped; useful to run by hand, too noisy to gate on.
  #
  # --offline is already zizmor's default, but stating it keeps this check hermetic
  # by contract: a future release that flips the default to online would otherwise
  # start wanting a token and a network round-trip mid-gate. The audits it costs us
  # are the ones resolving action refs upstream, which Dependabot already watches.
  # -q drops the per-file progress chatter and the "defaulting to offline" warning,
  # keeping findings — the only thing worth reading here.
  run_check "zizmor" zizmor -q --offline .github/workflows/
fi

if tool_ready prettier 'brew install prettier'; then
  # Prettier formats YAML and Markdown. Leave JSON out so the Xcode-generated
  # AppIcon icon.json keeps its original formatting.
  run_check "prettier --check" prettier --check '**/*.{yml,yaml,md}'
fi

# Structural lint for the repo's Markdown (config in .markdownlint.jsonc;
# prose-wrapping rules are off there since prettier owns Markdown formatting).
# What it skips — CLAUDE.md (a shim pointing at AGENTS.md), docs/ (plans and
# drafts), local scratch — is .markdownlint-cli2.jsonc's `ignores`, which
# markdownlint-cli2 applies to the files passed here too. markdownlint-cli2,
# the engine the VS Code extension bundles, so the editor, the pre-commit hook
# (.githooks/pre-commit) and this gate apply one rule set and one scope.
check_markdownlint() {
  git ls-files -z '*.md' | xargs -0 markdownlint-cli2
}
if tool_ready markdownlint-cli2 'brew install markdownlint-cli2'; then
  run_check "markdownlint" check_markdownlint
fi

if tool_ready shellcheck 'brew install shellcheck'; then
  # Static analysis for the project's shell scripts (release-*, check.sh
  # itself) — catches quoting bugs, unset vars, and unsafe patterns.
  #
  # The Claude Code hooks are included: they run on every file edit, so a quoting
  # bug there corrupts a source file rather than just failing a build, and nothing
  # else checked them. The `source` lines resolve through .shellcheckrc, so this
  # run and a lint of any one script alone agree (no SC1091 for a library that
  # isn't on the command line). (shfmt below deliberately still covers only
  # scripts/*.sh: the hooks predate any formatting check and haven't been reflowed.)
  #
  # One file per batch of four, a process per core: a single shellcheck over all
  # of them was a third of --portable's time. gcc format keeps each finding on one
  # line, so parallel output can't interleave mid-finding.
  check_shellcheck() {
    local jobs
    jobs="$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
    printf '%s\0' scripts/*.sh .claude/hooks/*.sh .githooks/pre-commit \
      | xargs -0 -P "$jobs" -n 4 shellcheck --format=gcc
  }
  run_check "shellcheck" check_shellcheck
fi

# Strict Swift 6.2 compiler flags stay aligned across Package.swift,
# scripts/ios-typecheck.sh, and both app project.yml specs. Pure text, so --portable.
check_strict_swift_flags_sync() {
  local flag file missing=""
  local upcoming=(
    ExistentialAny
    MemberImportVisibility
    InternalImportsByDefault
    InferIsolatedConformances
    ImmutableWeakCaptures
  )
  for flag in "${upcoming[@]}"; do
    grep -qF "\"$flag\"" "$REPO_ROOT/Package.swift" || missing+="  Package.swift: $flag"$'\n'
    for file in scripts/ios-typecheck.sh App/Blurt/project.yml App/BlurtiOS/project.yml; do
      grep -qF -- "-enable-upcoming-feature $flag" "$REPO_ROOT/$file" || missing+="  $file: $flag"$'\n'
    done
  done
  grep -qF ".strictMemorySafety()" "$REPO_ROOT/Package.swift" || missing+="  Package.swift: strictMemorySafety"$'\n'
  for file in scripts/ios-typecheck.sh App/Blurt/project.yml App/BlurtiOS/project.yml; do
    grep -qF -- "-strict-memory-safety" "$REPO_ROOT/$file" || missing+="  $file: -strict-memory-safety"$'\n'
  done
  if [ -n "$missing" ]; then
    echo "error: Swift 6.2 strict compiler flags drifted out of sync:" >&2
    printf '%s' "$missing" >&2
    return 1
  fi
  echo "Swift 6.2 strict flags aligned across Package.swift, ios-typecheck.sh, and both apps"
}
run_check "Swift 6.2 strict flags parity" check_strict_swift_flags_sync

# Brewfile and CI's lint job must install the same linters (minus build-only
# xcodegen and xcbeautify, which only the build jobs use). Pure text, so --portable.
check_brewfile_ci_sync() {
  local brew_tools ci_line missing="" tool
  brew_tools="$(sed -n 's/^brew "\([^"]*\)".*/\1/p' "$REPO_ROOT/Brewfile" | grep -vE '^(xcodegen|xcbeautify)$' | sort)"
  ci_line="$(awk '
    /- name: Install the linters/ { on = 1; next }
    on && /^[[:space:]]*- name:/ { exit }
    on && /for tool in / { sub(/.*for tool in /, ""); sub(/;.*/, ""); print; exit }
    on && /brew install / { sub(/.*brew install /, ""); print; exit }
  ' "$REPO_ROOT/.github/workflows/check.yml")"
  if [ -z "$brew_tools" ] || [ -z "$ci_line" ]; then
    echo "error: failed to parse Brewfile or check.yml's 'Install the linters' step" >&2
    return 1
  fi
  while IFS= read -r tool; do
    [ -n "$tool" ] || continue
    case " $ci_line " in
      *" $tool "*) ;;
      *) missing+="  $tool"$'\n' ;;
    esac
  done <<<"$brew_tools"
  if [ -n "$missing" ]; then
    echo "error: Brewfile linters missing from .github/workflows/check.yml's lint job:" >&2
    printf '%s' "$missing" >&2
    return 1
  fi
  echo "Brewfile linters match check.yml's lint job"
}
run_check "Brewfile ↔ check.yml linter parity" check_brewfile_ci_sync

# Every runnable shell script must have +x (sourced *-lib.sh libraries stay non-executable).
check_script_executable_bits() {
  local f bad=""
  for f in scripts/*.sh .claude/hooks/*.sh .githooks/pre-commit; do
    [ -f "$f" ] || continue
    case "$f" in
      *-lib.sh) continue ;;
    esac
    if [ ! -x "$f" ]; then
      bad+="  $f"$'\n'
    fi
  done
  if [ -n "$bad" ]; then
    echo "error: runnable shell scripts missing executable permission (+x):" >&2
    printf '%s' "$bad" >&2
    return 1
  fi
  echo "all runnable shell scripts are executable"
}
run_check "shell scripts executable (+x)" check_script_executable_bits

# The wrapper pins the formatter for every check mode. Leave style flags
# unset so shfmt reads the [{*.sh,.githooks/pre-commit}] block in .editorconfig.
run_check "shfmt --diff" scripts/shfmt.sh --diff scripts/*.sh .claude/hooks/*.sh .githooks/pre-commit

# Copy/paste detection over the Swift, shell and Python (config, thresholds and
# scope in .jscpd.json). Zero clones is the bar, tests included: a block repeated
# across tests wants a fixture or a helper, the way `makeSession` and `KeyboardRig`
# are. The pinned install in tools/jscpd (its lockfile is the one version pin) wins
# over any other copy on PATH: the tokenizer decides what counts as a clone, so
# another release could go red, or green, with no source change.
# minLines is 6 because jscpd 5.4.4 began reporting clones of exactly minLines
# lines, which earlier releases dropped: 6 keeps the bar where 5 had it.
jscpd_bin="$(pinned_bin tools/jscpd/node_modules/.bin tools/jscpd/package-lock.json)"
if [ -n "$jscpd_bin" ] && [ -x "$jscpd_bin/jscpd" ]; then
  PATH="$jscpd_bin:$PATH"
fi
if tool_ready jscpd 'npm ci --ignore-scripts --prefix tools/jscpd'; then
  run_check "jscpd (copy/paste)" jscpd
fi

# The evals (evals/) are the repo's only Python: offline decision support for the
# dictation API's cleanup instruction, not shipped code. Linted, formatted, type-
# checked and tested here anyway: a harness whose own correctness is unchecked is
# a bad instrument, and every tool is platform-independent, so all of it runs in
# the --portable subset too.
#
# ruff, mypy, pytest and coverage.py come from evals/.venv, locked with hashes in
# evals/uv.lock (`uv sync --project evals --locked`), and win over any other copy
# on PATH, as jscpd's pinned install does above: coverage has to share pytest's
# interpreter, and the lock means every machine runs one release of each. The venv
# is a single prerequisite, so there is no partial mode that would run the tests
# without the coverage gate. Every tool runs from evals/, where it finds its
# config in evals/pyproject.toml with no flags, and covers every harness directory
# there, so a new one is gated the moment it lands.
evals_bin="$(pinned_bin evals/.venv/bin evals/uv.lock)"
if [ -n "$evals_bin" ] && [ -x "$evals_bin/coverage" ]; then
  PATH="$evals_bin:$PATH"
fi

# The offline suites: corpus construction, disfluency injection, the scoring
# metric, the split disjointness, the CLI and the live/Voice Arena paths with the
# network faked. They need no network, no API key, and no third-party packages
# beyond pytest: everything that imports DSPy lives in program.py, which the tests
# assert never gets imported. That property is why this is cheap enough to gate
# on. One run under coverage.py, then the report enforces pyproject.toml's floor
# (100%, line + branch; program.py omitted, see the config). The data file lives
# in a fresh temp dir so a stale one can't leak in.
evals_coverage_gate() {
  local data_dir status=0
  # An explicit XXXXXX template: GNU mktemp (the --portable sandboxes) rejects
  # BSD's bare `-t prefix`, and an empty data_dir would aim coverage at /.coverage.
  data_dir="$(mktemp -d "${TMPDIR:-/tmp}/blurt-evals-coverage.XXXXXX")" || return 1
  COVERAGE_FILE="$data_dir/.coverage" coverage run -m pytest || status=1
  if [ "$status" -eq 0 ]; then
    COVERAGE_FILE="$data_dir/.coverage" coverage report || status=1
  fi
  rm -rf "$data_dir"
  return "$status"
}
if tool_ready coverage 'uv sync --project evals --locked'; then
  cd "$REPO_ROOT/evals"
  # Formatting authority for the Python. --check is the non-mutating half; run
  # `ruff format` in evals/ to fix.
  run_check "ruff format --check (evals)" ruff format --check
  # Lint: pyflakes/pycodestyle correctness plus import order, pyupgrade, and
  # bugbear. Line width is deliberately left to the formatter (see the config).
  run_check "ruff check (evals)" ruff check
  # Unannotated test bodies included: the useful parts of --strict without its
  # annotate-every-pytest-function cost.
  run_check "mypy (evals)" mypy
  run_check "pytest + coverage gate (evals)" evals_coverage_gate
fi

cd "$REPO_ROOT"
# Pure-bash unit tests for the release orchestrator's decision helpers. No Mac
# or network dependencies, so they run everywhere check.sh runs.
run_check "release-lib.sh unit tests" bash scripts/release.test.sh
run_check "Mac release publication" bash scripts/release-publish.test.sh
run_check "unsigned release handoff" bash scripts/release-handoff.test.sh
run_check "TestFlight build numbers" bash scripts/testflight.test.sh
run_check "iOS keyboard parity matrix selection" bash scripts/keyboard-parity-matrix.test.sh
# The Claude Code hooks run on every Bash call and edit, where a bug formats the
# wrong file or waves a push through rather than failing a build. Scratch repos
# and stub tools only, so --portable too.
run_check "Claude Code hook tests" bash scripts/hooks.test.sh
# The `gh api` scripts sessions lean on mid-incident (ci-failures.sh's log
# condensing and merge-queue lookup, open-issues.sh's closing-reference parsing):
# a stubbed gh answers from fixtures, so no network and --portable too.
run_check "gh script tests" bash scripts/gh-scripts.test.sh
run_check "iOS keyboard flow setup" bash scripts/ios-keyboard-flows.test.sh
run_check "iOS physical device selection" bash scripts/ios-device.test.sh

# The update-window notes are user-facing copy, so they get linted like code: the
# bump PR's TODO scaffold fails here until someone writes the notes, and the
# rules reject filler and developer jargon. Pure bash + perl, so --portable too.
run_check "release notes (release-notes)" bash scripts/check-release-notes.sh

# Collect every queued read-only check before starting the build or exiting.
drain_checks

# A failure above does NOT skip the block below, deliberately. A lint violation
# and a failing test are independent facts about the branch, and stopping here
# would put them back on separate runs — which is the thing this script's
# aggregation and its check ordering both exist to avoid. The cost is a
# ten-minute build on a run already known to be red; ^C is right there, and CI
# wants both answers regardless.
if [ "$PORTABLE" -eq 1 ]; then
  echo "==> portable mode: skipping swift test, coverage gate, sanitizers, app build,"
  echo "    UI tests, leaks, swiftlint analyze, periphery"
elif [ "$LINT_ONLY" -eq 1 ]; then
  echo "==> lint-only mode: skipping swift test, coverage gate, sanitizers, app build,"
  echo "    UI tests, leaks, swiftlint analyze, periphery"
else
  run_mac_build

  # Whole-app integration steps — CI-only by default. Both drive the *real* app,
  # and they don't just need a GUI session, they take one over: the XCUITest
  # runner steals keyboard focus and clicks for the length of the suite, and the
  # leak run launches Blurt with BLURT_LEAK_EXERCISE=1, which cycles dictation
  # through the key tap and pastes into whatever is frontmost. On a dev Mac that
  # makes the machine unusable for the several minutes they take, which is enough
  # reason on its own not to run them on every local `check.sh`.
  #
  # Under CI they run by default. Off CI they're skipped with a note unless
  # BLURT_INTEGRATION_TESTS=1 asks for them; scripts/uitest.sh and
  # scripts/leaks.sh also stay runnable directly, which is the same opt-in said
  # another way. So a local run is not the authority on these two: CI is.
  if is_ci; then
    INTEGRATION=1
  elif [ "${BLURT_INTEGRATION_TESTS:-}" = "1" ]; then
    INTEGRATION=1
    echo "note: BLURT_INTEGRATION_TESTS=1 — running the UI suite and leak scan;"
    echo "      they drive the real app, so hands off the keyboard until they finish"
  else
    INTEGRATION=0
  fi

  if [ "$INTEGRATION" -eq 1 ]; then
    # XCUITest integration suite (BlurtUITests). Part of the required gate: it
    # drives the real app (settings flows, the menu bar item, and the record →
    # transcribe → paste pipeline against offline stubs). Delegated to
    # scripts/uitest.sh so the ad-hoc signing the runner needs is defined in
    # exactly one place. It needs a GUI session (a windowserver), which the
    # macos-26 CI runner provides.
    #
    # Both scripts run as `bash …` from the repo root, i.e. in a child process
    # that can't move this shell's cwd, so nothing needs to re-cd between them.
    cd "$REPO_ROOT"
    bash scripts/uitest.sh

    # Whole-app leak check (scripts/leaks.sh). Drives the app under the Darwin
    # leak detector and fails only on leaks attributable to Blurt's own code (the
    # fixed set of system-framework XPC leaks is filtered out). Like the UI suite
    # it needs the GUI session the macos-26 runner provides.
    bash scripts/leaks.sh
  else
    echo "==> skipping the UI suite and leak scan (they take over the machine)"
    echo "    CI runs both on every PR and is the authority on them. To run them"
    echo "    here anyway: BLURT_INTEGRATION_TESTS=1 scripts/check.sh, or"
    echo "    scripts/uitest.sh / scripts/leaks.sh on their own."
  fi
fi

# The last two checks are aggregated like the source-only ones above: they need
# the build, but not each other. Each takes minutes — periphery runs its own
# xcodebuild — so having a swiftlint-analyze finding hide every periphery finding
# is the most expensive version of the one-red-run-at-a-time problem in this file.
# Both are scripts/mac-static.sh steps, which say what each runs and why.
if [ "$PORTABLE" -eq 0 ] && [ "$LINT_ONLY" -eq 0 ]; then
  if [ "$SWIFTLINT_READY" -eq 1 ]; then
    run_check "swiftlint analyze" env BLURT_MAC_BUILD_LOG="$APP_BUILD_LOG" "$REPO_ROOT/scripts/mac-static.sh" analyze
  fi
  run_check "periphery" env BLURT_MAC_DERIVED_DATA="$APP_BUILD_DERIVED" "$REPO_ROOT/scripts/mac-static.sh" periphery
fi

# The iPhone code's gates — its tests with BlurtiOSCore's coverage gate,
# `swiftlint analyze` and periphery over App/BlurtiOS (scripts/ios-check.sh) — so
# a local green covers both platforms. When IOS_GATES (above) says no, skipped
# with a note, as the UI suite is, and CI stays the authority.
if [ "$IOS_GATES" -eq 1 ]; then
  run_check "ios-check (App/BlurtiOS tests, coverage, analyze, periphery)" "$REPO_ROOT/scripts/ios-check.sh"
elif [ "$PORTABLE" -eq 0 ] && [ "$LINT_ONLY" -eq 0 ] && ! is_ci; then
  IOS_SKIPPED=1
  echo "==> ios-check skipped: no iOS ${IOS_SDK_VERSION:-?} simulator runtime (xcodebuild -downloadPlatform iOS)"
fi

# The closing line, and only when there is nothing to report — otherwise the exit
# trap has the last word. Printing "ok" above a list of failures would be worse
# than printing nothing at all.
if [ "${#FAILED_CHECKS[@]}" -eq 0 ]; then
  if [ "$PORTABLE" -eq 1 ]; then
    echo "==> ok (portable subset only — the full Swift build/tests NOT run; CI is the authority on green)"
  elif [ "$LINT_ONLY" -eq 1 ]; then
    echo "==> ok (read-only checks only — Swift build/tests, swiftlint analyze and periphery NOT run)"
  elif [ "${INTEGRATION:-0}" -eq 0 ]; then
    # Say it at the end too, where the reader is deciding whether this run means
    # "green": everything else passed, but the UI suite and leak scan did not run.
    echo "==> ok (UI suite + leak scan NOT run${IOS_SKIPPED:+, nor the iPhone gates} — CI covers those)"
  else
    echo "==> ok"
  fi
fi
