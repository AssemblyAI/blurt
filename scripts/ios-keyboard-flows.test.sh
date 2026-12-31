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
  'simctl ui '*appearance*)
    face="${*: -1}"
    echo "appearance:$face" >>"$CALLS"
    [ "$FAIL_STAGE" != "appearance:$face" ]
    ;;
  'simctl boot '* | 'simctl spawn '* | 'xcresulttool export attachments '*) ;;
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
report() {
  local label="$1" ok="$2"
  if [ "$ok" -eq 0 ]; then
    printf '  ok   %s\n' "$label"
  else
    printf '  FAIL %s (exit %s)\n%s\n' "$label" "$rc" "$out"
    fails=1
  fi
}
# Functions rather than bare `test`s before a `report "$?"`, which shellcheck flags (SC2319).
run_passed() { [ "$rc" -eq 0 ]; }
run_failed() { [ "$rc" -ne 0 ]; }
no_call() { ! grep -q "$1" "$CALLS"; }
both_faces() { [ "$(grep -c '^test:' "$CALLS")" = 2 ] && grep -qx 'test:light' "$CALLS" && grep -qx 'test:dark' "$CALLS"; }
for stage in bootstatus generate build install; do
  run "$stage"
  run_failed
  report "$stage failure exits nonzero" "$?"
  no_call '^test:'
  report "$stage failure never starts a keyboard test" "$?"
  no_call '^privacy$'
  report "$stage failure never grants the app microphone access" "$?"
  if [ "$stage" = build ]; then
    no_call '^install$'
    report 'failed build does not install a stale app' "$?"
  fi
done
run none
run_passed
report 'successful setup exits zero' "$?"
both_faces
report 'successful setup tests both faces' "$?"
run light
run_failed
report 'a failed face exits nonzero' "$?"
both_faces
report 'a failed light face still tests dark' "$?"
run appearance:dark
run_failed
report 'a failed appearance switch exits nonzero' "$?"
no_call '^test:dark$'
report 'a failed dark appearance never tests a mislabeled face' "$?"
grep -qx 'test:light' "$CALLS"
report 'the successful light face was still tested' "$?"
test "$(tail -n 1 "$CALLS")" = 'appearance:light'
report 'light appearance is restored after the failed face' "$?"
[[ "$out" == *'dark'*'appearance'* ]]
report 'failed appearance identifies the face and step' "$?"
exit "$fails"
