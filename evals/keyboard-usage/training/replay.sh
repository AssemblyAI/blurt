#!/bin/bash
# replay.sh MODELDIR TAG split... : swap weights into the built test host and replay splits of
# big.json (or $REPLAY_FILE) through KeyboardPhraseTests. MODELDIR "-" uses the models in the repo.
# BUILD=1 rebuilds the tests first. Logs go to the working folder.
set -euo pipefail
W="${BLURT_KEYBOARD_WORK:-$HOME/blurt-keyboard-training-work}"
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$REPO_ROOT"
source scripts/ios-lib.sh
ios_require_device replay
ARGS=("${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOS -derivedDataPath "$IOS_DERIVED" "${IOS_SIM_SIGNING[@]}")
MODEL="$W/$1"; TAG="$2"
[ "$1" = "-" ] && MODEL="$REPO_ROOT/App/BlurtiOS/BlurtKeyboard/NextWord"
shift 2
if [ -n "${BUILD:-}" ]; then
  ios_generate_project
  xcodebuild build-for-testing "${ARGS[@]}" "${IOS_SIM_BUILD[@]}" > "$W/$TAG.build.log" 2>&1 || { tail -30 "$W/$TAG.build.log"; exit 1; }
fi
for dest in $(find "$IOS_DERIVED/Build/Products" -type d -path "*BlurtKeyboard.appex/NextWord"); do
  cp "$MODEL/nextword.safetensors" "$MODEL/edit.safetensors" "$dest/"; echo "swapped $dest"
done
ios_wait_booted "$UDID"
for split in "$@"; do
  # dev and test are the phrases bundled with the tests; every other split comes from the file.
  FILE=TEST_RUNNER_BLURT_PHRASES_FILE="${REPLAY_FILE:-$W/big.json}"
  case $split in dev | test) FILE=BLURT_UNUSED=1 ;; esac
  env TEST_RUNNER_BLURT_PHRASES=$split "$FILE" xcodebuild test-without-building "${ARGS[@]}" \
    -destination "platform=iOS Simulator,id=$UDID" -only-testing:BlurtiOSTests/KeyboardPhraseTests \
    -parallel-testing-enabled NO -collect-test-diagnostics never > "$W/$TAG.$split.log" 2>&1 || true
  echo "$split $(grep -c "PHRASE|" "$W/$TAG.$split.log" || true)"
done
