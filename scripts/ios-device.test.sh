#!/usr/bin/env bash
# Exercise read-only preflight selection using the two devicectl JSON formats.
# Every devicectl call is stubbed; no real device, build, or install is involved.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-device-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
export DEVICE_FIXTURE="$tmp/devices.json" DEVICE_CALLS="$tmp/calls"
TEST_MKTEMP="$(command -v mktemp)"
export TEST_MKTEMP
cat >"$DEVICE_FIXTURE" <<'JSON'
{"result":{"devices":[
  {"identifier":"core-a","hardwareProperties":{"udid":"phone-a","serialNumber":"serial-a"},"deviceProperties":{"name":"Shared Phone"}},
  {"identifier":"core-d","hardwareProperties":{"udid":"phone-d","serialNumber":"serial-d"},"deviceProperties":{"name":"phone-b"}},
  {"identifier":"core-b","properties":{"hardware":{"udid":"phone-b","serialNumber":"serial-b"},"state":{"name":"Shared Phone"}}},
  {"identifier":"core-c","properties":{"hardware":{"udid":"phone-c","serialNumber":"serial-c"},"state":{"name":"Unique Phone"}}},
  {"identifier":"core-empty","properties":{"hardware":{"serialNumber":"serial-missing"},"state":{"name":"Missing UDID"}}},
  {"identifier":"core-a","properties":{"hardware":{"udid":"phone-a","serialNumber":"serial-a"},"state":{"name":"Shared Phone"}}},
  {"identifier":"core-c","hardwareProperties":{"udid":"phone-c","serialNumber":"serial-c"},"deviceProperties":{"name":"Unique Phone"}}
]}}
JSON
cat >"$tmp/bin/mktemp" <<'MOCK'
#!/usr/bin/env bash
# The production script uses macOS mktemp's -t prefix form.
if [ "$*" = '-d -t blurt-device' ]; then
  exec "$TEST_MKTEMP" -d "${TMPDIR:-/tmp}/blurt-device-fixture.XXXXXX"
fi
exec "$TEST_MKTEMP" "$@"
MOCK
cat >"$tmp/bin/xcrun" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  'devicectl list devices --json-output '*)
    cp "$DEVICE_FIXTURE" "${@: -1}"
    ;;
  'devicectl list devices --filter '*)
    echo available >>"$DEVICE_CALLS"
    cp "$DEVICE_FIXTURE" "${@: -1}"
    ;;
  'devicectl device info details '* | 'devicectl device info lockState '* | 'devicectl device info apps '*)
    printf '%s %s\n' "$4" "$6" >>"$DEVICE_CALLS"
    case "$4" in
      details) echo '{"result":{"deviceProperties":{"developerModeStatus":"enabled"}}}' ;;
      lockState) echo '{"result":{"unlockedSinceBoot":true}}' ;;
      apps) echo '{"result":{"apps":[]}}' ;;
    esac >"${@: -1}"
    ;;
  *) echo "Unexpected devicectl action: $*" >&2; exit 2 ;;
esac
MOCK
printf '#!/bin/bash\nexit 99\n' >"$tmp/bin/xcodebuild"
cp "$tmp/bin/xcodebuild" "$tmp/bin/xcodegen"
chmod +x "$tmp/bin/"*
failures=0
preflight_for() {
  : >"$DEVICE_CALLS"
  result=0
  output="$(PATH="$tmp/bin:$PATH" BLURT_DEVICE="$1" bash "$root/scripts/ios-device.sh" preflight 2>&1)" || result=$?
}
expect() {
  local name="$1"
  shift
  if "$@"; then
    echo "  ok   $name"
  else
    printf '  FAIL %s (status %s)\n%s\n' "$name" "$result" "$output"
    failures=$((failures + 1))
  fi
}
selected() {
  local wanted="$1" udid="$2"
  preflight_for "$wanted"
  expect "$wanted resolves" test "$result" -eq 0
  expect "$wanted reads only $udid" test "$(grep '^details ' "$DEVICE_CALLS")" = "details $udid"
}
selected phone-a phone-a
selected serial-b phone-b
selected core-b phone-b
selected 'Unique Phone' phone-c
# A hardware identifier is preferable to an unrelated phone's display name.
selected phone-b phone-b
for device in 'Shared Phone' 'Missing UDID' unknown; do
  preflight_for "$device"
  expect "$device is rejected" test "$result" -ne 0
  expect "$device triggers no device-specific preflight" test ! -s "$DEVICE_CALLS"
  case "$device" in
    'Shared Phone') expect 'ambiguous name diagnostic recommends an identifier' grep -q 'matches multiple devices.*UDID' <<<"$output" ;;
    'Missing UDID') expect 'missing UDID diagnostic' grep -q 'no hardware UDID' <<<"$output" ;;
    unknown) expect 'unknown selector diagnostic' grep -q "no device 'unknown'" <<<"$output" ;;
  esac
done
exit "$failures"
