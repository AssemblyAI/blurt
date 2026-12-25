#!/bin/bash
# The coverage gate's hardware-only exclusions, and a check that they still fit
# the tree.
#
# check.sh's coverage step leaves files that only real hardware can exercise out
# of the engine's line count. The list is a regex per file, so it drifts two ways
# without anyone noticing:
#
#   - Splitting an excluded file for the file-length budget makes a new
#     `X+Something.swift` the regex doesn't match, and its untestable lines quietly
#     count against the floor (#570's two `+Interruption` files, #597).
#   - A file renamed or deleted leaves a pattern that excludes nothing.
#
# So every split of an excluded file must be classified — excluded too, or named
# in COVERED_SPLITS as pure logic the tests reach — and every pattern must still
# match a file. Pure text, so check.sh --portable runs it.
#
# Usage:
#   check-coverage-excludes.sh               check the tree
#   check-coverage-excludes.sh --regex       print llvm-cov's -ignore-filename-regex
#   check-coverage-excludes.sh --self-test   the check against scratch trees

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE=Sources/BlurtEngine

# Hardware-only files, as regexes over paths under Sources/BlurtEngine/. Why each
# one is here is documented beside the coverage step in check.sh; keep the list
# tight — exclude only code that genuinely cannot run without hardware.
HARDWARE_ONLY=(
  'Audio/MicCapture(\+Input|\+Interruption)?\.swift'
  'Audio/AudioRoute(Monitor)?\.swift'
  'Audio/AudioInputDevices\.swift'
  'Audio/CaptureSessionRecorder(\+Interruption)?\.swift'
  'TTS/StreamingPCMPlayer\.swift'
  'Audio/SystemAudioRecorder\.swift'
  'Audio/MeetingMicProbe\.swift'
  'Command/SystemVoiceCommandPerformer[^/]*\.swift'
  'Command/SystemScreenReader\.swift'
  'Command/WindowArrangement\.swift'
  'Accessibility/AXRead\+Node\.swift'
)

# Splits of an excluded file that hold device-free logic the tests do reach, so
# they stay in the count. Paths under Sources/BlurtEngine/.
COVERED_SPLITS=(
  Audio/MicCapture+Meter.swift                     # meter math (MicCaptureFormatTests)
  Audio/CaptureSessionRecorder+AudioSettings.swift # the format request (MicCaptureFormatTests)
  Audio/CaptureSessionRecorder+BringUp.swift       # the refused-input mapping (MicCaptureFormatTests)
)

# llvm-cov's -ignore-filename-regex: the tests themselves plus HARDWARE_ONLY.
ignore_regex() {
  local IFS='|'
  echo "Tests/|${HARDWARE_ONLY[*]}"
}

# check ROOT: prints one line per problem, exit 1 if any.
check() {
  python3 - "$1" "$ENGINE" "${#HARDWARE_ONLY[@]}" "${HARDWARE_ONLY[@]}" "${COVERED_SPLITS[@]}" <<'PY'
import os, re, sys

root, engine, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
patterns, covered = sys.argv[4:4 + n], sys.argv[4 + n:]
base = os.path.join(root, engine)
files = sorted(
    os.path.relpath(os.path.join(d, f), base)
    for d, _, fs in os.walk(base) for f in fs if f.endswith(".swift")
)
# llvm-cov searches the whole path, unanchored; anchor at a path component so
# `Audio/MicCapture\.swift` can't also match `Audio/OtherMicCapture.swift`.
compiled = [(p, re.compile(r"(^|/)" + p + "$")) for p in patterns]
def excluded(path):
    return any(rx.search(path) for _, rx in compiled)

problems = []
for p, rx in compiled:
    if not any(rx.search(f) for f in files):
        problems.append(f"pattern '{p}' matches no file under {engine}/ — drop or fix it")
for c in covered:
    if c not in files:
        problems.append(f"COVERED_SPLITS names {c}, which doesn't exist")
    elif excluded(c):
        problems.append(f"{c} is in COVERED_SPLITS and excluded too — pick one")
for f in files:
    stem = os.path.basename(f)[:-len(".swift")]
    if "+" not in stem:
        continue
    parent = os.path.join(os.path.dirname(f), stem.split("+", 1)[0] + ".swift")
    if excluded(parent) and not excluded(f) and f not in covered:
        problems.append(
            f"{engine}/{f} splits the coverage-excluded {parent}: add it to HARDWARE_ONLY "
            "if only hardware runs it, or to COVERED_SPLITS if the tests reach it"
        )
for line in problems:
    print(line)
sys.exit(1 if problems else 0)
PY
}

self_test() {
  local dir failed=0
  dir="$(mktemp -d)"
  trap 'rm -rf "$dir"' RETURN

  # A tree holding exactly what the lists name passes.
  local f
  for f in Audio/MicCapture.swift Audio/AudioRoute.swift Audio/AudioInputDevices.swift \
    Audio/CaptureSessionRecorder.swift TTS/StreamingPCMPlayer.swift Audio/SystemAudioRecorder.swift \
    Audio/MeetingMicProbe.swift Command/SystemVoiceCommandPerformer.swift Command/SystemScreenReader.swift Command/WindowArrangement.swift Accessibility/AXRead+Node.swift \
    Accessibility/AXRead.swift "${COVERED_SPLITS[@]}"; do
    mkdir -p "$dir/$ENGINE/$(dirname "$f")"
    : >"$dir/$ENGINE/$f"
  done
  expect() { # expect pass|fail DESCRIPTION
    if check "$dir" >/dev/null; then local got=pass; else local got=fail; fi
    if [ "$got" = "$1" ]; then
      echo "  ok   $2"
    else
      echo "  FAIL $2 (got $got)" >&2
      failed=1
    fi
  }
  expect pass "the listed files pass"

  # A split of an excluded file nobody classified fails (as #570 once did).
  : >"$dir/$ENGINE/Audio/MicCapture+Reconnect.swift"
  expect fail "an unclassified split of an excluded file fails"
  rm "$dir/$ENGINE/Audio/MicCapture+Reconnect.swift"

  # A split the pattern already covers passes; a split of a covered file is no concern.
  : >"$dir/$ENGINE/Command/SystemVoiceCommandPerformer+Screen.swift"
  : >"$dir/$ENGINE/Accessibility/AXRead+Cast.swift"
  expect pass "splits the patterns match, or of covered files, pass"

  # A pattern that matches nothing fails.
  rm "$dir/$ENGINE/Audio/MeetingMicProbe.swift"
  expect fail "a pattern matching no file fails"
  : >"$dir/$ENGINE/Audio/MeetingMicProbe.swift"

  # A pattern matches at a path component, not inside a longer name.
  rm "$dir/$ENGINE/Audio/MicCapture.swift"
  : >"$dir/$ENGINE/Audio/OtherMicCapture.swift"
  expect fail "a pattern doesn't match inside a longer file name"
  rm "$dir/$ENGINE/Audio/OtherMicCapture.swift"
  : >"$dir/$ENGINE/Audio/MicCapture.swift"

  # A covered split that's gone fails.
  rm "$dir/$ENGINE/${COVERED_SPLITS[0]}"
  expect fail "a missing COVERED_SPLITS entry fails"

  # The regex llvm-cov gets keeps the tests out and carries every pattern.
  local regex
  regex="$(ignore_regex)"
  case "$regex" in
    'Tests/|Audio/MicCapture(\+Input|\+Interruption)?\.swift|'*'|Accessibility/AXRead\+Node\.swift') echo "  ok   --regex prints the llvm-cov filter" ;;
    *)
      echo "  FAIL --regex printed '$regex'" >&2
      failed=1
      ;;
  esac
  return "$failed"
}

case "${1:-}" in
  --regex) ignore_regex ;;
  --self-test) self_test ;;
  "")
    if ! out="$(check "$REPO_ROOT")"; then
      echo "$out" >&2
      exit 1
    fi
    echo "coverage exclusions: every pattern matches, every split is classified"
    ;;
  *)
    echo "usage: $0 [--regex | --self-test]" >&2
    exit 2
    ;;
esac
