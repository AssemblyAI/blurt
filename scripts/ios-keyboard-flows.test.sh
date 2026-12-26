#!/usr/bin/env bash
# Exercise keyboard-flow orchestration with synthetic Xcode/simctl fixtures.
# Never boot a simulator, build an app, or use a microphone or API key.
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-ios-flows-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/scripts" "$tmp/App/BlurtiOS" "$tmp/bin"
cp "$root"/scripts/{ios-keyboard-flows,ios-lib}.sh "$tmp/scripts/"
export CALLS="$tmp/calls"

cat >"$tmp/bin/xcrun" <<'SH'
#!/usr/bin/env bash
case "$*" in
  'simctl list devices available -j')
    echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone 18 Pro","udid":"fake-simulator"}]}}'
    ;;
  'simctl bootstatus '*) echo bootstatus >>"$CALLS"; [ "$FAIL_STAGE" != bootstatus ] ;;
  'simctl install '*) echo install >>"$CALLS"; [ "$FAIL_STAGE" != install ] ;;
  'simctl privacy '*) echo privacy >>"$CALLS" ;;
  'simctl boot '* | 'simctl spawn '* | 'simctl ui '* | 'xcresulttool export attachments '*) ;;
  *) echo "unexpected xcrun: $*" >&2; exit 2 ;;
esac
SH
cat >"$tmp/bin/xcodegen" <<'SH'
#!/usr/bin/env bash
echo generate >>"$CALLS"
[ "$FAIL_STAGE" != generate ]
SH
cat >"$tmp/bin/xcodebuild" <<'SH'
#!/usr/bin/env bash
case "$1" in
  build) echo build >>"$CALLS"; [ "$FAIL_STAGE" != build ] ;;
  test)
    echo "test:$TEST_RUNNER_BLURT_PROBE_ARGS" >>"$CALLS"
    echo 'FLOW-OK synthetic'
    [ "$FAIL_STAGE" != "$TEST_RUNNER_BLURT_PROBE_ARGS" ]
    ;;
  *) echo "unexpected xcodebuild: $*" >&2; exit 2 ;;
esac
SH
chmod +x "$tmp/bin/"*

fails=0
run() {
  local stage="$1"
  : >"$CALLS"
  rc=0
  out="$(PATH="$tmp/bin:$PATH" FAIL_STAGE="$stage" BLURT_SIM_FRESH=0 \
    BLURT_SIM_RUNTIME='' BLURT_SIM_DEVICE='iPhone 18 Pro' BLURT_DEBUG_API_KEY='' \
    BLURT_DERIVED_DATA="$tmp/derived" bash "$tmp/scripts/ios-keyboard-flows.sh" --out "$tmp/out" 2>&1)" || rc=$?
}
check() {
  local label="$1"
  shift
  if "$@"; then
    printf '  ok   %s\n' "$label"
  else
    printf '  FAIL %s (exit %s)\n%s\n' "$label" "$rc" "$out"
    fails=1
  fi
}
no_test() { ! grep -q '^test:' "$CALLS"; }
no_install() { ! grep -q '^install$' "$CALLS"; }
no_privacy() { ! grep -q '^privacy$' "$CALLS"; }
both_faces() { [ "$(grep -c '^test:' "$CALLS")" = 2 ] && grep -qx 'test:light' "$CALLS" && grep -qx 'test:dark' "$CALLS"; }
for stage in bootstatus generate build install; do
  run "$stage"
  check "$stage failure exits nonzero" test "$rc" -ne 0
  no_test
  check "$stage failure never starts a keyboard test" test "$?" = 0
  no_privacy
  check "$stage failure never grants the app microphone access" test "$?" = 0
  if [ "$stage" = build ]; then
    no_install
    check 'failed build does not install a stale app' test "$?" = 0
  fi
done
run none
check 'successful setup exits zero' test "$rc" = 0
both_faces
check 'successful setup tests both faces' test "$?" = 0
run light
check 'a failed face exits nonzero' test "$rc" -ne 0
both_faces
check 'a failed light face still tests dark' test "$?" = 0
exit "$fails"
