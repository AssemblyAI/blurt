#!/usr/bin/env bash
# Exercise device selection and contact-sheet evidence with offline fixtures.
# All Xcode and simctl operations go to stubs, never to actual simulators.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-parity-matrix-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/scripts" "$tmp/App/BlurtiOS" "$tmp/bin"
cp "$root"/scripts/{keyboard-parity-matrix,ios-lib}.sh "$tmp/scripts/"
export CALLS="$tmp/calls"
export SIM_FIXTURE="$tmp/devices.json"
export ATTACHMENT_MODE=complete CROP_FAILURE=none
cat >"$SIM_FIXTURE" <<'JSON'
{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[
  {"name":"iPhone 17 Pro","udid":"iphone-present"},
  {"name":"iPad Pro 11-inch (M5)","udid":"ipad-present"}
]}}
JSON

cat >"$tmp/bin/xcrun" <<'SH'
#!/usr/bin/env bash
case "$*" in
  'simctl list devices available -j') cat "$SIM_FIXTURE" ;;
  'simctl boot '*) echo "$*" >>"$CALLS" ;;
  'simctl bootstatus '*) echo "$*" >>"$CALLS" ;;
  'simctl spawn '*' defaults read -g AppleKeyboards') echo com.assemblyai.blurt.iphone.keyboard ;;
  'simctl install '* | 'simctl ui '*) ;;
  'xcresulttool export attachments '*)
    if [ "$ATTACHMENT_MODE" = complete ]; then
      mkdir -p "$7"
      touch "$7/apple.png" "$7/blurt.png"
      cat >"$7/manifest.json" <<'JSON'
[{"attachments":[
  {"suggestedHumanReadableName":"parity-apple-portrait-light-alpha_0_fixture.png","exportedFileName":"apple.png"},
  {"suggestedHumanReadableName":"parity-blurt-portrait-light-alpha_0_fixture.png","exportedFileName":"blurt.png"}
]}]
JSON
    fi
    ;;
  *)
    echo "unexpected xcrun: $*" >&2
    exit 2
    ;;
esac
SH
cat >"$tmp/bin/xcodegen" <<'SH'
#!/usr/bin/env bash
exit 0
SH
cat >"$tmp/bin/xcodebuild" <<'SH'
#!/usr/bin/env bash
case "$1" in
  build | test) echo "$*" >>"$CALLS" ;;
  *) exit 2 ;;
esac
SH
cat >"$tmp/bin/sips" <<'SH'
#!/usr/bin/env bash
if [ "$1" = -g ]; then
  printf 'pixelWidth: 100\npixelHeight: 200\n'
  exit 0
fi
case "$CROP_FAILURE:$*" in
  first:*parity-apple-* | later:*parity-blurt-*)
    echo "simulated crop error" >&2
    exit 2
    ;;
esac
touch "${@: -1}"
SH
cat >"$tmp/bin/swift" <<'SH'
#!/usr/bin/env bash
[ "$2" = sheet ] || exit 2
echo "$*" >>"$CALLS"
touch "$4"
SH
chmod +x "$tmp/bin/"*

fails=0
run() {
  local device="$1"
  shift
  : >"$CALLS"
  rc=0
  output="$(PATH="$tmp/bin:$PATH" BLURT_SIM_DEVICE="$device" BLURT_SIM_RUNTIME=26.5 \
    BLURT_DERIVED_DATA="$tmp/derived" bash "$tmp/scripts/keyboard-parity-matrix.sh" \
    "$@" --out "$tmp/out" 2>&1)" || rc=$?
}
check() {
  local label="$1"
  shift
  if "$@"; then
    printf '  ok   %s\n' "$label"
  else
    printf '  FAIL %s (exit %s)\n%s\n' "$label" "$rc" "$output"
    fails=1
  fi
}
for device in 'iPad Pro 13-inch (M5)' 'iPhone 16e'; do
  run "$device" --single
  check "$device missing exits zero" test "$rc" = 0
  check "$device missing is explicitly skipped" grep -q "skipping single ($device" <<<"$output"
  check "$device missing never starts another simulator" test ! -s "$CALLS"
done
run 'iPad Pro 11-inch (M5)' --single
check 'present iPad exits zero' test "$rc" = 0
check 'present iPad runs on its own device' grep -q '^simctl boot ipad-present$' "$CALLS"
check 'present iPad probes the iPad destination' grep -q 'platform=iOS Simulator,id=ipad-present' "$CALLS"
check 'present iPad writes its contact sheet' test -f "$tmp/out/single/sheet.png"
run 'iPhone 17 Pro' --single
check 'present iPhone exits zero' test "$rc" = 0
check 'present iPhone runs on its own device' grep -q '^simctl boot iphone-present$' "$CALLS"
check 'present iPhone probes the iPhone destination' grep -q 'platform=iOS Simulator,id=iphone-present' "$CALLS"
run ''
check 'default matrix exits zero' test "$rc" = 0
check 'missing iPad Pro 13-inch matrix target is skipped' grep -q 'skipping ipad-13-pro' <<<"$output"
check 'missing iPad mini matrix target is skipped' grep -q 'skipping ipad-mini' <<<"$output"
check 'missing classic-runtime target is skipped' grep -q 'skipping iphone-classic' <<<"$output"
check 'default matrix runs only its two installed targets' test "$(grep -c '^simctl boot ' "$CALLS")" = 2
# An installed target must not report success if the evidence cannot be produced.
for failure in first later; do
  CROP_FAILURE="$failure" run 'iPhone 17 Pro' --single
  check "$failure crop failure exits nonzero" test "$rc" -ne 0
  check "$failure crop failure has a clear diagnostic" grep -q 'could not crop parity screenshots' <<<"$output"
  check "$failure crop failure produces no partial contact sheet" test ! -e "$tmp/out/single/sheet.png"
done
ATTACHMENT_MODE=missing run 'iPhone 17 Pro' --single
check 'missing screenshot attachments exit nonzero' test "$rc" -ne 0
check 'missing screenshots have a clear diagnostic' grep -q 'no parity screenshots exported' <<<"$output"
exit "$fails"
