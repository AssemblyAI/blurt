#!/bin/bash
# Run screenshot + geometry parity tests comparing Apple's real keyboard against
# Blurt's native keyboard across every target where the keyboard changes
# (iPhone iOS 26 glass, iPhone iOS 18 classic, iPad 11", iPad 13" Pro, iPad mini,
# portrait & landscape, light & dark), and composite side-by-side contact sheets.
# A missing simulator is skipped; an installed target with no screenshots or a
# failed crop fails the run instead of leaving a misleading contact sheet.
#
#   scripts/keyboard-parity-matrix.sh                       # default matrix (all available targets)
#   BLURT_SIM_DEVICE="iPad Pro 11-inch (M5)" scripts/keyboard-parity-matrix.sh --single
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=scripts/ios-lib.sh
source "$REPO_ROOT/scripts/ios-lib.sh"
DERIVED="$IOS_DERIVED"
OUT="$REPO_ROOT/.build/design/parity-screenshots"
SINGLE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --single)
      SINGLE=1
      shift
      ;;
    --out)
      OUT="${2:?}"
      shift 2
      ;;
    *)
      echo "usage: keyboard-parity-matrix.sh [--single] [--out DIR]" >&2
      exit 2
      ;;
  esac
done

run_target() {
  local label="$1" device="$2" runtime="$3"
  local dir="$OUT/$label"
  local picked udid name
  picked="$(BLURT_SIM_RUNTIME="$runtime" ios_pick_device "$device")"
  udid="${picked%%	*}"
  name="${picked#*	}"
  # The shared selector falls back to any iPhone for convenience. A labelled
  # matrix target must instead be skipped when its exact device is absent.
  if [ -z "$picked" ] || [ "$name" != "$device" ]; then
    echo "note: skipping $label ($device, iOS ${runtime:-latest}) — simulator not installed"
    return 0
  fi
  ios_wait_booted "$udid"
  rm -rf "$dir"
  mkdir -p "$dir"
  ios_build_install "$udid" "$DERIVED"
  local installed_keyboards
  installed_keyboards="$(xcrun simctl spawn "$udid" defaults read -g AppleKeyboards 2>/dev/null || true)"
  case "$installed_keyboards" in
    *com.assemblyai.blurt.iphone.keyboard*) ;;
    *)
      xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array \
        "en_US@sw=QWERTY;hw=Automatic" "emoji@sw=Emoji" "com.assemblyai.blurt.iphone.keyboard"
      # Restart the simulator so kbd reloads the updated AppleKeyboards list.
      xcrun simctl shutdown "$udid" 2>/dev/null || true
      ios_wait_booted "$udid"
      ;;
  esac
  xcrun simctl ui "$udid" appearance light

  echo "==> capturing Apple vs Blurt parity screenshots on $name ($label)"
  xcodebuild test "${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOSProbe \
    -only-testing:BlurtiOSProbe/KeyboardParityScreenshotProbe \
    -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$DERIVED" \
    -resultBundlePath "$dir/parity-shots.xcresult" "${IOS_SIM_SIGNING[@]}" -collect-test-diagnostics never -quiet
  ios_export_attachments "$dir/parity-shots.xcresult" "$dir"

  # Wait for every crop to succeed before building the sheet. Process substitution
  # hides Python's exit status, which could turn partial evidence into success.
  local captions=() caption_lines item
  if ! caption_lines="$(
    python3 - "$dir" <<'PY'
import glob, os, subprocess, sys
directory = sys.argv[1]
for path in sorted(glob.glob(os.path.join(directory, "parity-*.png"))):
    if path.endswith("-crop.png"):
        continue
    out_path = path[:-4] + "-crop.png"
    dims = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", path], capture_output=True, text=True, check=True).stdout
    vals = dict(line.strip().split(": ") for line in dims.splitlines() if ": " in line)
    w, h = int(vals["pixelWidth"]), int(vals["pixelHeight"])
    ch = h * 45 // 100
    subprocess.run(["sips", "-c", str(ch), str(w), "--cropOffset", str(h - ch - 1), "0", path, "--out", out_path], check=True, stdout=subprocess.DEVNULL)
    label = os.path.basename(path)[:-4].removeprefix("parity-")
    print(f"{label}={out_path}")
PY
  )"; then
    echo "keyboard-parity-matrix: could not crop parity screenshots for $label" >&2
    return 1
  fi
  if [ -z "$caption_lines" ]; then
    echo "keyboard-parity-matrix: no parity screenshots exported for $label" >&2
    return 1
  fi
  while IFS= read -r item; do
    [ -n "$item" ] && captions+=("$item")
  done <<<"$caption_lines"
  swift "$REPO_ROOT/scripts/design-diff.swift" sheet --out "$dir/sheet.png" --columns 2 --scale 0.5 \
    "${captions[@]}" >/dev/null
  echo "keyboard-parity-matrix: $label sheet at $dir/sheet.png"
}

ios_generate_project
mkdir -p "$OUT"

if [ "$SINGLE" = "1" ]; then
  run_target "single" "${BLURT_SIM_DEVICE:-$IOS_DEFAULT_DEVICE}" "${BLURT_SIM_RUNTIME:-}"
else
  run_target "iphone-glass" "${BLURT_SIM_DEVICE:-iPhone 17 Pro}" "26.5"
  run_target "iphone-classic" "iPhone 16e" "18.6"
  run_target "ipad-11" "iPad Pro 11-inch (M5)" "26.5"
  run_target "ipad-13-pro" "iPad Pro 13-inch (M5)" "26.5"
  run_target "ipad-mini" "iPad mini (A17 Pro)" "26.5"
fi
