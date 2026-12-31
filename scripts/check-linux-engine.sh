#!/bin/bash
# Builds and tests an allowlisted slice of BlurtEngine with the Linux Swift toolchain (#596).
#
# The engine imports AVFoundation, CoreMedia, `os` and CryptoKit, so it can't build on Linux and
# every engine compile error used to cost a ~21-minute CI run. But much of it is pure logic that
# imports Foundation, Dispatch, Synchronization or nothing. This script copies an explicit
# allowlist of those files, and the tests that use only them, into a generated SwiftPM package
# carrying Package.swift's `strictSettings`, then runs `swift build` and `swift test` on it.
#
# A full build, not `swiftc -typecheck`: #578 found that `-typecheck` accepts a `Mutex` in a
# closure's capture list, which the full compile rejects ("borrowed and cannot be consumed" is a
# SIL diagnostic, emitted after type checking). And the test target catches the test-only errors,
# such as a `mutating` call inside `#expect` (#570's first CI run).
#
# The lists:
#   ENGINE_SOURCES  paths under Sources/BlurtEngine. Each one is here because a listed test needs
#                   it, or because #596 named it. Together they must compile on their own: a
#                   listed file that starts using a type from an unlisted file fails this check.
#                   Add that file when it is portable too; otherwise take the dependent file (and
#                   the tests that need it) off the list, and say why in the commit.
#   ENGINE_TESTS    paths under Tests/BlurtEngineTests that use only the listed sources.
# A listed file that is missing (renamed, deleted) fails loudly rather than being skipped, the
# same way the coverage gate refuses to vanish; so does a file fenced whole behind `#if os(macOS)`,
# which compiles to nothing here and would read as coverage it doesn't give. Keep both lists sorted.
# To grow them, add a file and run this script: the compiler names whatever else it needs.
#
# `strictSettings` is read out of the real Package.swift, never copied, so the two can't drift.
# Linux honours every entry (Swift 6.2.4, as on CI's Xcode 26), so none is dropped.
#
# The package is regenerated on every run from the lists, under a cache directory outside the
# repo (BLURT_LINUX_ENGINE_CACHE, default ~/.cache/blurt-linux-engine/<checkout>), at a stable
# path with file times preserved, so a repeated run rebuilds only what changed: ~15 s cold, about
# a second warm. Outside the repo so jscpd and the linters never see the copies.
#
# Usage:
#   check-linux-engine.sh              build and test the allowlist (skips if `swift` is absent)
#   check-linux-engine.sh --self-test  the list checks and the generator, without building
#
# Exit 1 on a missing or invalid listed file, a build error or a failing test.

set -euo pipefail
# Byte order for the sorted-lists rule, the same on every machine.
export LC_ALL=C

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

ENGINE_SOURCES=(
  Audio/AudioTransport.swift
  Audio/BoundedHop.swift
  Audio/CaptureFailureWording.swift
  Audio/CaptureInterruption+Watchdog.swift
  Audio/CaptureInterruption.swift
  Audio/MicCaptureError.swift
  Audio/MicLiveness.swift
  Audio/SoundPack.swift
  Audio/SoundPackCatalog.swift
  BlurtError.swift
  BrowserCatalog.swift
  Bundle+Version.swift
  Collection+OnlyElement.swift
  Command/AppLink.swift
  Command/DestructiveGuard.swift
  Command/KeyChord.swift
  Command/MediaKey.swift
  Command/NameMatch.swift
  Command/ScreenContext.swift
  Command/ScrollDirection.swift
  Command/VoiceCommandStep.swift
  Command/WindowOperation.swift
  Config/APIKeyDisplay.swift
  Config/APIKeyGateway.swift
  Config/AutomationConsent.swift
  Config/InMemoryAPIKeyStore.swift
  Config/MediaPlayerApp.swift
  Config/OutputScript.swift
  Duration+Milliseconds.swift
  Error+Cancellation.swift
  FocusCapture/FocusCapture+Pure.swift
  Injection/InsertionSeparator.swift
  Injection/TargetSecurity.swift
  NetworkFailure.swift
  NetworkFailureProviding.swift
  Permissions/PermissionStatus.swift
  Permissions/SetupReadiness.swift
  Pipeline/MediaPauseGate.swift
  Pipeline/MeetingAutoRecord.swift
  Pipeline/MenuBarStatus.swift
  Pipeline/OverlayUIState.swift
  Pipeline/PillNotice.swift
  Pipeline/PipelinePhase.swift
  Pipeline/RecordingEdge.swift
  Pipeline/RecordingEdgeDetector.swift
  Pipeline/RecordingQuietStop.swift
  Pipeline/StreamBroadcaster.swift
  Pipeline/TextShortcut.swift
  Pipeline/TextShortcutExpander.swift
  Providers/ChatCompleting.swift
  Providers/ChatModelTier.swift
  Providers/ChatReply+Whole.swift
  Providers/ChatReply.swift
  Providers/ChatRequest+Deterministic.swift
  Providers/ChatRequest.swift
  Providers/GatewayClient.swift
  Providers/GatewayConnection.swift
  Providers/GatewayReplyError.swift
  Providers/KeyValidation.swift
  Providers/SpeechSynthesizing.swift
  Rewrite/MessageComposing.swift
  Rewrite/SelectionEdges.swift
  Rewrite/SelectionRequestPrompt.swift
  Rewrite/SelectionRewriteError.swift
  Rewrite/SelectionRewriter.swift
  Rewrite/SelectionRewriting.swift
  STT/CredentialFingerprint.swift
  STT/FileTranscription.swift
  STT/FileTranscriptionPhase.swift
  STT/LiveTurn.swift
  STT/SpeakerTurn+Labels.swift
  STT/SpeakerTurn.swift
  STT/TranscriberError.swift
  STT/TranscriptLLM.swift
  STT/TranscriptTransform.swift
  STT/TranscriptionContext.swift
  String+Normalization.swift
  TTS/PCMSchedule.swift
  TTS/ReadAloudLLMError.swift
  TTS/ReadAloudVoice.swift
)

ENGINE_TESTS=(
  APIKeyDisplayTests.swift
  APIKeyGatewayTests.swift
  AppLinkTests.swift
  BlurtErrorTests.swift
  BoundedHopTests.swift
  BrowserCatalogTests.swift
  BundleVersionTests.swift
  CancellationTests.swift
  CaptureInterruptionTests.swift
  CaptureWatchdogTests.swift
  DestructiveGuardTests.swift
  FocusCaptureTests+Following.swift
  FocusCaptureTests.swift
  GatewayReplyTests.swift
  InsertionSeparatorBasisTests.swift
  InsertionSeparatorTests.swift
  KeyInjectorResolveInsertTests.swift
  MediaPauseGateTests.swift
  MediaPlayerAppTests.swift
  MeetingAutoRecordTests.swift
  MenuBarStatusPresentationTests.swift
  MenuBarStatusTests.swift
  NameMatchTests.swift
  OnlyElementTests.swift
  OverlayUIStateAccessibilityLabelTests.swift
  OverlayUIStateNoticeDwellTests.swift
  OverlayUIStateTests.swift
  PCMScheduleTests.swift
  PipelinePhaseIsCapturingTests.swift
  PipelinePhaseTests.swift
  RecordingEdgeDetectorTests.swift
  RecordingQuietStopTests.swift
  SetupReadinessTests.swift
  SoundPackCatalogTests.swift
  SoundPackTests.swift
  SpeakerTurnLabelTests.swift
  StreamBroadcasterTests.swift
  StringNormalizationTests.swift
  Stubs/TestClock.swift
  Stubs/WaitBudget.swift
  Stubs/WaitTimedOut.swift
  Stubs/WaitUntil.swift
  TextShortcutExpanderTests.swift
  WaitBudgetTests.swift
)

# Prints Package.swift's `let strictSettings … = [` block through its closing `]`; fails when the
# block is missing or unterminated, so a reshaped Package.swift stops this check rather than
# silently building without the settings.
strict_settings() {
  awk '
    /^let strictSettings: \[SwiftSetting\] = \[$/ { inside = 1 }
    inside { print }
    inside && /^\]$/ { closed = 1; exit }
    END { if (!closed) exit 1 }
  ' "$1"
}

# Checks one list: $1 the directory it is relative to, $2 its name for messages, the rest the
# entries. Reports every problem, then returns 1 if there was any.
check_list() {
  local dir="$1" what="$2"
  shift 2
  local bad=0 entry previous=""
  for entry in "$@"; do
    if [ -n "$previous" ] && ! [[ "$previous" < "$entry" ]]; then
      echo "error: $what is not sorted and unique at '$entry' (after '$previous')" >&2
      bad=1
    fi
    previous="$entry"
    if [ ! -f "$dir/$entry" ]; then
      echo "error: $what lists $entry, which no longer exists — move the entry with a rename," >&2
      echo "       drop it with a deletion (scripts/check-linux-engine.sh)" >&2
      bad=1
      continue
    fi
    if fenced_whole "$dir/$entry"; then
      echo "error: $what lists $entry, which is fenced whole to macOS and compiles to nothing here" >&2
      bad=1
    fi
  done
  return "$bad"
}

# True when file $1's code (comments and blank lines aside) is one `#if os(macOS)` or
# `#if canImport(AppKit)` block from first line to last. A file that only fences its imports
# (AudioTransport's CoreAudio) is not.
fenced_whole() {
  awk '
    /^[[:space:]]*(\/\/|$)/ { next }
    { n++ }
    n == 1 && !/^#if (os\(macOS\)|canImport\(AppKit\))/ { opener = 0; exit }
    n == 1 { opener = 1 }
    /^[[:space:]]*#if/ { depth++ }
    /^[[:space:]]*#endif/ { depth--; if (depth == 0) closed_at = n }
    END { exit !(opener && closed_at == n) }
  ' "$1"
}

# Writes the package's manifest to stdout: the engine slice as a library named BlurtEngine (so the
# tests' `@testable import BlurtEngine` resolves), its tests, and the real `strictSettings`.
manifest() {
  local settings
  settings="$(strict_settings "$1")" || {
    echo "error: no 'let strictSettings: [SwiftSetting] = [ … ]' block in $1" >&2
    return 1
  }
  cat <<EOF
// swift-tools-version:6.2
// Generated by scripts/check-linux-engine.sh from the repo's Package.swift. Don't edit.
import PackageDescription

$settings

let package = Package(
  name: "BlurtEngineLinux",
  platforms: [.macOS(.v26), .iOS(.v26)],
  targets: [
    .target(name: "BlurtEngine", swiftSettings: strictSettings),
    .testTarget(name: "BlurtEngineTests", dependencies: ["BlurtEngine"], swiftSettings: strictSettings),
  ]
)
EOF
}

# Copies the listed files into package directory $1, keeping their times so an unchanged file
# isn't rebuilt. The trees are emptied first: a file dropped from a list must leave the package.
populate() {
  local pkg="$1" entry
  rm -rf "$pkg/Sources" "$pkg/Tests"
  for entry in "${ENGINE_SOURCES[@]}"; do
    mkdir -p "$pkg/Sources/BlurtEngine/$(dirname "$entry")"
    cp -p "$REPO_ROOT/Sources/BlurtEngine/$entry" "$pkg/Sources/BlurtEngine/$entry"
  done
  for entry in "${ENGINE_TESTS[@]}"; do
    mkdir -p "$pkg/Tests/BlurtEngineTests/$(dirname "$entry")"
    cp -p "$REPO_ROOT/Tests/BlurtEngineTests/$entry" "$pkg/Tests/BlurtEngineTests/$entry"
  done
}

# Rewrites the package's paths in compiler output to the repo's, so a diagnostic names the file
# to edit. The package mirrors the repo's layout, so dropping the prefix is the whole mapping.
relabel() {
  local prefix="$1/" line
  while IFS= read -r line; do
    printf '%s\n' "${line//"$prefix"/}"
  done
}

# Runs `swift "$@"` in package $1 with scratch path $2, quietly: the relabelled log is printed
# only when the step fails, and otherwise just its last line.
run_swift() {
  local pkg="$1" scratch="$2" log status=0
  shift 2
  log="$(swift "$@" --package-path "$pkg" --scratch-path "$scratch" 2>&1)" || status=$?
  if [ "$status" -ne 0 ]; then
    printf '%s\n' "$log" | relabel "$pkg" >&2
    return "$status"
  fi
  printf '%s\n' "$log" | grep -E 'Build complete|Test run with' | tail -n 1 || true
}

self_test() {
  local dir failed=0 out
  dir="$(mktemp -d "${TMPDIR:-/tmp}/linux-engine.XXXXXX")"
  # shellcheck disable=SC2064 # expand now: $dir is local
  trap "rm -rf '$dir'" RETURN

  if out="$(manifest "$REPO_ROOT/Package.swift")" \
    && grep -q '^let strictSettings: \[SwiftSetting\] = \[$' <<<"$out" \
    && grep -q '^\]$' <<<"$out" \
    && grep -q 'strictMemorySafety()' <<<"$out" \
    && grep -q 'treatAllWarnings' <<<"$out"; then
    echo "  ok   the manifest carries Package.swift's strictSettings"
  else
    echo "  FAIL the manifest lost Package.swift's strictSettings" >&2
    failed=1
  fi

  printf 'let strictSettings: [SwiftSetting] = [\n  .strictMemorySafety(),\n' >"$dir/Unterminated.swift"
  if manifest "$dir/Unterminated.swift" >/dev/null 2>&1; then
    echo "  FAIL an unterminated strictSettings block passed" >&2
    failed=1
  else
    echo "  ok   a missing or unterminated strictSettings block fails"
  fi

  mkdir -p "$dir/list/Audio"
  printf 'enum A {}\n' >"$dir/list/Audio/A.swift"
  printf 'enum B {}\n' >"$dir/list/B.swift"
  printf '// A test.\n\n#if os(macOS)\n  enum C {}\n#endif\n' >"$dir/list/C.swift"
  printf '#if os(macOS)\n  import CoreAudio\n#endif\n\nenum D {}\n' >"$dir/list/D.swift"
  if check_list "$dir/list" probe Audio/A.swift B.swift D.swift >/dev/null 2>&1; then
    echo "  ok   present, sorted, portable files pass, a fenced import included"
  else
    echo "  FAIL present, sorted, portable files failed" >&2
    failed=1
  fi
  local name entries
  for name in missing unsorted duplicate fenced; do
    case "$name" in
      missing) entries=(Audio/A.swift Gone.swift) ;;
      unsorted) entries=(B.swift Audio/A.swift) ;;
      duplicate) entries=(B.swift B.swift) ;;
      fenced) entries=(B.swift C.swift) ;;
    esac
    if check_list "$dir/list" probe "${entries[@]}" >/dev/null 2>&1; then
      echo "  FAIL a $name entry passed" >&2
      failed=1
    else
      echo "  ok   a $name entry fails"
    fi
  done

  out="$(printf '%s\n' "$dir/pkg/Sources/BlurtEngine/Audio/A.swift:3:5: error: x" | relabel "$dir/pkg")"
  if [ "$out" = "Sources/BlurtEngine/Audio/A.swift:3:5: error: x" ]; then
    echo "  ok   diagnostics name the repo's path"
  else
    echo "  FAIL relabelled to: $out" >&2
    failed=1
  fi

  if check_list "$REPO_ROOT/Sources/BlurtEngine" ENGINE_SOURCES "${ENGINE_SOURCES[@]}" >/dev/null 2>&1 \
    && check_list "$REPO_ROOT/Tests/BlurtEngineTests" ENGINE_TESTS "${ENGINE_TESTS[@]}" >/dev/null 2>&1; then
    echo "  ok   both allowlists hold"
  else
    echo "  FAIL an allowlist entry is missing, unsorted or fenced (run without --self-test)" >&2
    failed=1
  fi
  return "$failed"
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit
fi
if [ "$#" -gt 0 ]; then
  echo "error: unknown argument '$1' (the only flag is --self-test)" >&2
  exit 2
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "note: swift not installed; skipping (scripts/install-linux-swift.sh)"
  exit 0
fi

listed=0
check_list "$REPO_ROOT/Sources/BlurtEngine" ENGINE_SOURCES "${ENGINE_SOURCES[@]}" || listed=1
check_list "$REPO_ROOT/Tests/BlurtEngineTests" ENGINE_TESTS "${ENGINE_TESTS[@]}" || listed=1
[ "$listed" -eq 0 ] || exit 1

# One cache per checkout, so worktrees don't rebuild over each other.
CACHE="${BLURT_LINUX_ENGINE_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/blurt-linux-engine/$(printf '%s' "$REPO_ROOT" | cksum | cut -d ' ' -f 1)}"
PKG="$CACHE/package"
mkdir -p "$PKG"
# The manifest is replaced only when it changed: a new one makes SwiftPM re-plan the build.
manifest "$REPO_ROOT/Package.swift" >"$CACHE/Package.swift.next"
if cmp -s "$CACHE/Package.swift.next" "$PKG/Package.swift"; then
  rm -f "$CACHE/Package.swift.next"
else
  mv "$CACHE/Package.swift.next" "$PKG/Package.swift"
fi
populate "$PKG"

echo "${#ENGINE_SOURCES[@]} engine files, ${#ENGINE_TESTS[@]} test files (package in $PKG)"
if ! run_swift "$PKG" "$CACHE/build" build --build-tests; then
  echo "error: the allowlisted engine slice doesn't build on Linux; CI's would fail the same way." >&2
  echo "       Only when the error is a listed file needing an unlisted one ('cannot find … in scope'," >&2
  echo "       'no such module'): list that file too if it is portable, else take the dependent file" >&2
  echo "       (and its tests) off scripts/check-linux-engine.sh's lists, and say why in the commit." >&2
  exit 1
fi
run_swift "$PKG" "$CACHE/build" test --skip-build
