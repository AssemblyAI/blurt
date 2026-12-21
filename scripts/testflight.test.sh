#!/usr/bin/env bash
# Exercise the actual bump and push decision in a disposable checkout. Never
# contact a remote, sign with an Apple identity or submit a build.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-testflight-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
spec=App/BlurtiOS/project.yml
mkdir -p "$tmp/scripts" "$tmp/App/BlurtiOS"
cp "$root"/scripts/{testflight,testflight-external,ios-lib,release-lib,check-release-notes}.sh "$tmp/scripts/"
cd "$tmp"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q
git config user.name "TestFlight test"
git config user.email "test@example.invalid"
git config commit.gpgsign false
git config core.hooksPath /dev/null

reject() {
  if scripts/testflight.sh "$@" >/dev/null 2>&1; then
    echo "unexpected success: $*" >&2
    exit 1
  fi
}

target() {
  printf '  %s:\n    CFBundleShortVersionString: "0.1.1"\n    CFBundleVersion: "%s"\n' "$1" "$2"
}
{
  target BlurtiOS 8
  target BlurtKeyboard 8
} >"$spec"
git add .
git commit -qm base
base="$(git rev-parse HEAD)"
result="$(scripts/testflight.sh resolve "$base")"
[ -z "$result" ]
reject resolve 0000000000000000000000000000000000000000
for bad in 7 8 09 10000 '9/foo' '9.1' '9;echo injected'; do
  reject bump "$bad"
done

write_notes() {
  printf '<!-- context only -->\n\n- Improve keyboard suggestions\n' >"release-notes/ios/$1.md"
  git commit -qm "Write notes" -- "release-notes/ios/$1.md"
}

[ "$(scripts/testflight.sh bump)" = 9 ]
[ "$(git diff --name-only "$base")" = "$spec"$'\nrelease-notes/ios/9.md' ]
[ "$(git diff --numstat "$base" -- "$spec" | cut -f1,2)" = $'2\t2' ]
reject resolve "$base"
if scripts/check-release-notes.sh >/dev/null; then
  echo "untouched TestFlight notes passed lint" >&2
  exit 1
fi
write_notes 9
scripts/check-release-notes.sh
[ "$(scripts/testflight.sh resolve "$base")" = $'build=9\nversion=0.1.1' ]
git tag ios-v0.1.1-build.9
echo change >App/BlurtiOS/app
git add App/BlurtiOS/app
git commit -qm "Improve keyboard suggestions"
git tag v1.0.0
[ "$(scripts/testflight.sh bump 13)" = 13 ]
grep -q 'Commits since ios-v0.1.1-build.9' release-notes/ios/13.md
grep -q 'Improve keyboard suggestions' release-notes/ios/13.md
write_notes 13
[ "$(scripts/testflight.sh resolve "$base")" = $'build=13\nversion=0.1.1' ]

echo '# ordinary project edit' >>"$spec"
result="$(scripts/testflight.sh resolve "$(git rev-parse HEAD)")"
[ -z "$result" ]
reject bump 14
git restore "$spec"
sed -i.bak '1,3s/0\.1\.1/0.1.2/' "$spec"
reject resolve "$base"
rm "$spec.bak"
target BlurtiOS 7 >"$spec"
reject resolve "$base"
target BlurtKeyboard 8 >>"$spec"
reject resolve "$base"
target BlurtiOS 7 >"$spec"
target BlurtKeyboard 7 >>"$spec"
reject resolve "$base"
git restore "$spec"

# Stub the entire GitHub boundary. A retry sees the existing tag and reads
# the prerelease without a second create. Keep captures out of the worktree.
mkdir -p "$tmp/.git/bin"
cat >"$tmp/.git/bin/gh" <<'SH'
#!/bin/bash
set -eu
echo "$*" >>.git/calls
case "$2" in
  repos/test/blurt/actions/runs/42) cat .git/run.json; exit 0 ;;
  'repos/test/blurt/actions/runs/42/jobs?filter=all&per_page=100') cat .git/jobs.json; exit 0 ;;
  create) cat >.git/body ;;
  view) ;;
  *) exit 1 ;;
esac
echo "https://example.invalid/releases/tag/$3"
SH
chmod +x "$tmp/.git/bin/gh"
export PATH="$tmp/.git/bin:$PATH" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_STEP_SUMMARY="$tmp/.git/summary"
GITHUB_SHA="$(git rev-parse HEAD)"
export GITHUB_SHA
GITHUB_REF=refs/heads/other reject prerelease
GITHUB_SHA="$base" reject prerelease
[ ! -f .git/calls ]
scripts/testflight.sh prerelease
tag=ios-v0.1.1-build.13
grep -Fx "release create $tag --target $GITHUB_SHA --prerelease --latest=false --title Blurt for iOS 0.1.1 (TestFlight build 13) --notes-file -" .git/calls
grep -Fx -- '- Improve keyboard suggestions' .git/body
[ "$(head -1 .git/body)" = "Install Blurt on iPhone or iPad with TestFlight → https://testflight.apple.com/join/rbC3JhtD" ]
grep -q 'until Apple approves' .git/body
if grep -q 'context only' .git/body; then exit 1; fi
git tag "$tag"
reject resolve "$base"
scripts/testflight.sh prerelease
grep -q "^release view $tag " .git/calls
git tag -f "$tag" "$base"
reject prerelease
[ "$(grep -c '^release create ' .git/calls)" = 1 ]
echo "TestFlight bump, merge and prerelease checks passed"

# Fake both Apple tools. Check the scope and JSON of each write, and exercise
# retries without credentials, an Apple account or network access.
cat >.git/bin/xcrun <<'SH'
#!/bin/bash
set -eu
[ -z "${ASC_KEY_P8_BASE64+x}" ]
[ "$1 $2" = 'altool --generate-jwt' ]
[ "$(cat "$8")" = fake ]
echo 'eyJfake.token.signature' >&2
SH
cat >.git/bin/curl <<'SH'
#!/bin/bash
set -eu
[ "$1" = -q ]
read -r header
[ "$header" = 'Authorization: Bearer eyJfake.token.signature' ]
while [ "$1" != --request ]; do shift; done
method="$2"
shift 2
if [ "$1" = --data ]; then
  payload="$2"
  shift 2
fi
path="${1#https://api.appstoreconnect.apple.com/v1/}"
if [ "$method" != GET ]; then
  echo "$method $path" >>.git/writes
  jq -e . >/dev/null <<<"$payload"
fi
case "$method ${path%%\?*}" in
  "GET apps")
    [ "$path" = 'apps?filter[bundleId]=com.assemblyai.blurt.iphone' ]
    echo '{"data":[{"id":"app"}]}' ;;
  "GET betaGroups")
    if [[ "$path" == *'filter[builds]'* ]]; then
      # App Store Connect rejects two relationship filters on one request.
      [ "$path" = 'betaGroups?filter[builds]=build&filter[id]=public' ] || {
        echo '{"errors":[{"code":"PARAMETER_ERROR.INVALID","detail":"Only one relationship filter can be applied."}]}'
        exit 22
      }
      case "$mode" in
        unavailable) exit 22 ;;
        new | partial) echo '{"data":[]}' ;;
        *) echo '{"data":[{"id":"public"}]}' ;;
      esac
    else
      [ "$path" = 'betaGroups?filter[app]=app&filter[isInternalGroup]=false&filter[publicLinkEnabled]=true&limit=200' ]
      echo '{"data":[{"id":"public","attributes":{"publicLink":"https://testflight.apple.com/join/rbC3JhtD","isInternalGroup":false,"publicLinkEnabled":true}},{"id":"other","attributes":{"publicLink":"another"}}]}' \
        | jq --arg mode "$mode" 'if $mode == "disabled" then .data[0].attributes.publicLinkEnabled = false else . end'
    fi ;;
  "GET builds")
    [[ "$path" == *'filter[app]=app&filter[version]=13&filter[preReleaseVersion.version]=0.1.1&filter[preReleaseVersion.platform]=IOS&filter[processingState]=VALID&filter[expired]=false&filter[buildAudienceType]=APP_STORE_ELIGIBLE' ]]
    if [ "$mode" = ambiguous ]; then echo '{"data":[{},{}]}'; else echo '{"data":[{"id":"build"}]}'; fi ;;
  "GET builds/build/buildBetaDetail")
    jq -n --arg state "$MOCK_STATE" --arg mode "$mode" '{data:{id:"detail",attributes:{externalBuildState:$state,autoNotifyEnabled:($mode != "new")}}}' ;;
  "GET betaBuildLocalizations")
    [ "$path" = 'betaBuildLocalizations?filter[build]=build&filter[locale]=en-US' ]
    case "$mode" in
      new) echo '{"data":[]}' ;;
      edit) echo '{"data":[{"id":"loc","attributes":{"whatsNew":"old"}}]}' ;;
      *) echo '{"data":[{"id":"loc","attributes":{"whatsNew":"- Improve keyboard suggestions"}}]}' ;;
    esac ;;
  "POST betaBuildLocalizations" | "PATCH betaBuildLocalizations/loc")
    jq -e '.data.attributes.whatsNew == "- Improve keyboard suggestions" and
      (.data.id == "loc" or (.data.attributes.locale == "en-US" and .data.relationships.build.data.id == "build"))' <<<"$payload" ;;
  "PATCH buildBetaDetails/detail") jq -e '.data.attributes.autoNotifyEnabled' <<<"$payload" ;;
  "POST builds/build/relationships/betaGroups") jq -e '.data == [{type:"betaGroups",id:"public"}]' <<<"$payload" ;;
  "POST betaAppReviewSubmissions" | "POST buildBetaNotifications")
    [ "$mode" != fail ] || exit 22
    jq -e '.data.relationships.build.data == {type:"builds",id:"build"}' <<<"$payload" ;;
  *) exit 1 ;;
esac
SH
chmod +x .git/bin/{curl,xcrun}
export RUNNER_TEMP="$tmp/.git" ASC_KEY_ID=FAKE ASC_ISSUER_ID=fake ASC_KEY_P8_BASE64=ZmFrZQ==
export mode=new MOCK_STATE=READY_FOR_BETA_SUBMISSION
GITHUB_REF=refs/heads/other reject external
export mode=disabled
reject external
export mode=ambiguous
reject external
export mode=new MOCK_STATE=BETA_REJECTED
reject external
export MOCK_STATE=READY_FOR_BETA_SUBMISSION
mode=unavailable reject external
[ ! -f .git/writes ]
scripts/testflight.sh external
[ "$(cat .git/writes)" = $'POST betaBuildLocalizations\nPATCH buildBetaDetails/detail\nPOST builds/build/relationships/betaGroups\nPOST betaAppReviewSubmissions' ]
export mode=fail
reject external
: >.git/writes
mode=retry
for MOCK_STATE in WAITING_FOR_BETA_REVIEW IN_BETA_REVIEW IN_BETA_TESTING; do
  scripts/testflight.sh external >.git/external.log
  grep -Fq "External TestFlight 0.1.1 (13) — $MOCK_STATE." .git/external.log
  grep -Fxq -f .git/external.log .git/summary
done
[ ! -s .git/writes ]
mode=edit MOCK_STATE=READY_FOR_BETA_TESTING scripts/testflight.sh external
[ "$(cat .git/writes)" = $'PATCH betaBuildLocalizations/loc\nPOST buildBetaNotifications' ]
[ -z "$(find .git -name '*.p8' -print)" ]
echo "External TestFlight distribution checks passed"

# A script fix has landed after upload. Only the original commit may be tagged.
export GITHUB_REPOSITORY=test/blurt GITHUB_EVENT_NAME=workflow_dispatch
original="$GITHUB_SHA"
git commit --allow-empty -qm "Fix distribution"
GITHUB_SHA="$(git rev-parse HEAD)"
upload_run() {
  jq -n --arg sha "$original" --arg event "$1" \
    '{path:".github/workflows/testflight.yml",event:$event,head_branch:"main",status:"completed",head_sha:$sha}' >.git/run.json
}
upload_job() {
  jq -n --arg sha "${3:-$original}" --arg job "$1" --arg result "$2" \
    '{jobs:[{head_sha:$sha,name:$job,conclusion:$result}]}' >.git/jobs.json
}
upload_run push
upload_job 'TestFlight 0.1.1 (13)' success
reject resume 42 # conflicting tag
git tag -d "$tag"
GITHUB_REF=refs/heads/other reject resume 42
GITHUB_EVENT_NAME=push reject resume 42
reject resume '42/jobs'
reject prerelease
reject external
upload_run pull_request
reject resume 42
upload_run push
upload_job 'TestFlight 0.1.1 (9)' success
reject resume 42
upload_job 'TestFlight 0.1.1 (13)' failure
reject resume 42
upload_job 'TestFlight 0.1.1 (13)' success
[ "$(scripts/testflight.sh resume 42)" = "resume_sha=$original" ]

# A skipped job displays its literal YAML name. Exercise that same name in
# recovery, where the upload commit must still prove both version numbers.
upload_name="$(sed -n '/^  upload:$/,/^  [^ ]/s/^    name: //p' "$root/.github/workflows/testflight.yml")"
[ "$upload_name" = "Upload to TestFlight" ]
upload_job "$upload_name" skipped
reject resume 42
upload_job "$upload_name" success "$base"
reject resume 42
upload_job "$upload_name" success
[ "$(scripts/testflight.sh resume 42)" = "resume_sha=$original" ]
git show "HEAD:$spec" | sed 's/0\.1\.1/0.1.2/g' >"$spec"
reject resume 42
git show "ios-v0.1.1-build.9:$spec" >"$spec"
reject resume 42
git restore "$spec"
export RESUME_SHA="$original"
reject upload "$tmp"
: >.git/writes
mode=partial MOCK_STATE=READY_FOR_BETA_SUBMISSION scripts/testflight.sh external
[ "$(cat .git/writes)" = $'POST builds/build/relationships/betaGroups\nPOST betaAppReviewSubmissions' ]
: >.git/calls
scripts/testflight.sh prerelease
grep -F "release create $tag --target $original " .git/calls
echo '- Change the notes after upload' >>release-notes/ios/13.md
git commit -qm "Change notes" -- release-notes/ios/13.md
GITHUB_SHA="$(git rev-parse HEAD)"
reject resume 42
echo "TestFlight distribution recovery checks passed"

# Exercise the archive path with independent SDKs for Xcode and each product.
# An up-to-date runner alone doesn't prove which SDK built the keyboard.
cat >.git/bin/xcrun <<'SH'
#!/bin/bash
set -eu
[ "$*" = "--sdk iphoneos --show-sdk-version" ]
echo "$MOCK_SDK"
SH
cat >.git/bin/plutil <<'SH'
#!/bin/bash
set -eu
id=com.assemblyai.blurt.iphone
sdk="$APP_SDK"
exe=BlurtiOS
if [[ "$4" == */BlurtKeyboard.appex/Info.plist ]]; then
  id+=.keyboard
  sdk="$KEYBOARD_SDK"
  exe=BlurtKeyboard
fi
case "$2" in
  ApplicationProperties.ApplicationPath) echo "$ARCHIVE_APP" ;;
  CFBundleIdentifier) echo "$id" ;;
  CFBundleExecutable) echo "$exe" ;;
  CFBundleVersion) echo 13 ;;
  CFBundleShortVersionString) echo 0.1.1 ;;
  DTSDKName) echo "$sdk" ;;
  NSCameraUsageDescription) [ "$exe" = BlurtiOS ] && [ "$EXTRA" != no-camera-string ] ;;
  *) exit 1 ;;
esac
SH
cat >.git/bin/codesign <<'SH'
#!/bin/bash
set -eu
if [ "$1" = -d ]; then
  printf '<plist version="1.0"><dict><key>com.apple.security.application-groups</key><array><string>group.com.assemblyai.blurt.iphone</string>'
  if [ "$EXTRA" = group ]; then echo '<string>group.other</string>'; fi
  echo '</array>'
  if [ "$EXTRA" = permission ]; then echo '<key>other</key><true/>'; fi
  echo '</dict></plist>'
fi
SH
for stub in .git/bin/{xcodebuild,xcodegen} scripts/check-package-pins.sh; do
  printf '#!/bin/bash\nexit 0\n' >"$stub"
  chmod +x "$stub"
done
chmod +x .git/bin/{plutil,codesign}
export ARCHIVE_APP=Applications/BlurtiOS.app EXTRA=""
products="$tmp/Blurt.xcarchive/Products/Applications"
mkdir -p "$products/BlurtiOS.app/PlugIns/BlurtKeyboard.appex"
export MOCK_SDK=27.0 APP_SDK=iphoneos27.0 KEYBOARD_SDK=iphoneos27.0
scripts/testflight.sh archive "$tmp"
MOCK_SDK=26.5 reject archive "$tmp"
APP_SDK=iphoneos26.5 reject archive "$tmp"
KEYBOARD_SDK=iphoneos26.5 reject archive "$tmp"
KEYBOARD_SDK=iphonesimulator27.0 reject archive "$tmp"
APP_SDK=iphoneos27.invalid reject archive "$tmp"
MOCK_SDK=28.1 APP_SDK=iphoneos28.1 KEYBOARD_SDK=iphoneos28.1 scripts/testflight.sh archive "$tmp"
scripts/testflight.sh verify "$tmp"
APP_SDK=iphoneos26.5 reject verify "$tmp"
KEYBOARD_SDK=iphoneos26.5 reject verify "$tmp"
ARCHIVE_APP=Applications/Other.app reject verify "$tmp"
EXTRA=group reject verify "$tmp"
EXTRA=permission reject verify "$tmp"
EXTRA=no-camera-string reject verify "$tmp"
mkdir "$products/BlurtiOS.app/PlugIns/Other.appex"
reject verify "$tmp"
echo "TestFlight archive checks passed"

# altool exits 0 when Apple refuses a build in processing (build 17). The
# status lines it prints decide, in the shape altool writes them.
printf '=                BUILD-STATUS: VALID\n=               IMPORT-STATUS: IMPORTED\n' >.git/altool.log
scripts/testflight.sh require-processed .git/altool.log
printf '=                BUILD-STATUS: FAILED\n=               IMPORT-STATUS: FAILED\n' >.git/altool.log
reject require-processed .git/altool.log
printf '=                BUILD-STATUS: VALID\n=               IMPORT-STATUS: FAILED\n' >.git/altool.log
reject require-processed .git/altool.log

# App Store processing refuses the app without this purpose string
# (ITMS-90683) for as long as it links the engine's AVCaptureDevice recorder.
grep -q '^        NSCameraUsageDescription: ' "$root/$spec" || {
  echo "missing NSCameraUsageDescription in $spec" >&2
  exit 1
}
