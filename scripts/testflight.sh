#!/usr/bin/env bash
# TestFlight workflow steps. Only upload and external use Apple credentials.
set -euo pipefail
# Keep the encoded key out of child processes, including the preflight checks.
export -n ASC_KEY_P8_BASE64

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=scripts/release-lib.sh
source scripts/release-lib.sh
# shellcheck source=scripts/ios-lib.sh
source scripts/ios-lib.sh

spec=App/BlurtiOS/project.yml
team=B2VQF7Q2QY
bundle=com.assemblyai.blurt.iphone
invite=https://testflight.apple.com/join/rbC3JhtD

# The app and extension each declare both numbers. Don't silently accept a
# missing or divergent second value, including on the old side of a push.
pair() {
  awk -F'"' -v key="$1" '
    $1 ~ "^[[:space:]]*" key ":[[:space:]]*$" {
      if (++n == 1) value = $2
      if ("v" $2 != "v" value || NF != 3) bad = 1
    }
    END { if (bad || n != 2 || !value) exit 1; print value }
  ' || die "expected two matching quoted $1 values in $spec"
}

valid_build() {
  [[ "$1" =~ ^[1-9][0-9]{0,3}$ ]] || die "expected an integer build from 1 to 9999"
}

build="$(pair CFBundleVersion <"$spec")"
valid_build "$build"
version="$(pair CFBundleShortVersionString <"$spec")"
is_semver "$version" || die "expected X.Y.Z in $spec"
tag="ios-v$version-build.$build"
notes="release-notes/ios/$build.md"

check_notes() {
  [ -f "$notes" ] || die "missing TestFlight notes at $notes"
  lint_release_notes <"$notes" >&2 || die "fix $notes before releasing"
}

bump() {
  local next="${1:-$((build + 1))}"
  valid_build "$next"
  [ "$next" -gt "$build" ] || die "build $next must be higher than $build"
  require_clean_tree "bumping TestFlight"
  local file="release-notes/ios/$next.md" previous
  if [ ! -f "$file" ]; then
    # Before the first iOS tag, use the last build edit as the baseline.
    previous="$(git describe --tags --abbrev=0 --match 'ios-v*-build.*' HEAD 2>/dev/null \
      || git log -1 --format=%H -G 'CFBundleVersion:' -- "$spec")"
    [ -n "$previous" ] || die "could not find the previous iOS build"
    mkdir -p release-notes/ios
    git log --format=%s "$previous..HEAD" -- App/BlurtiOS App/Shared Sources \
      | release_notes_template "$previous" >"$file"
  fi
  sed -i.bak -E "s/^([[:space:]]*CFBundleVersion:[[:space:]]*)\"$build\"/\\1\"$next\"/" "$spec"
  [ "$(pair CFBundleVersion <"$spec")" = "$next" ] || die "build edit failed"
  rm -f "$spec.bak"
  git add "$file"
  git commit -m "chore(ios): bump TestFlight build to $next" -- "$spec" "$file" >&2
  echo "$next"
}

resolve() {
  local previous
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] || die "missing previous commit"
  previous="$(git show "$1:$spec" | pair CFBundleVersion)"
  valid_build "$previous"
  [ "$build" -ge "$previous" ] || die "TestFlight build decreased from $previous to $build"
  if [ "$build" -gt "$previous" ]; then
    check_notes
    if git show-ref --verify --quiet "refs/tags/$tag"; then
      die "$tag already exists — check the original release before uploading again"
    fi
    echo "build=$build"
    echo "version=$version"
  fi
}

# ITMS-90725 applies to the build SDK, independently of the iOS deployment target.
require_ios_sdk() {
  local sdk="$1" source="$2"
  if [[ ! "$sdk" =~ ^iphoneos([1-9][0-9]*)(\.[0-9]+)*$ ]] || [ "${BASH_REMATCH[1]}" -lt 27 ]; then
    die "ITMS-90725: $source uses '$sdk'. Build with the iOS 27 SDK or later (Xcode 27+)."
  fi
}

verify_bundle() {
  local path="$1" id="$2" executable="$3" plist="$1/Info.plist" sdk
  [ "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$id" ] || die "unexpected bundle at $path"
  [ "$(plutil -extract CFBundleExecutable raw "$plist")" = "$executable" ] || die "unexpected executable in $id"
  [ "$(plutil -extract CFBundleVersion raw "$plist")" = "$build" ] || die "wrong build in $id"
  [ "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$version" ] || die "wrong version in $id"
  sdk="$(plutil -extract DTSDKName raw "$plist")" || die "missing DTSDKName in $id"
  require_ios_sdk "$sdk" "$id"
}

verify_app() {
  local app="$1" kind="$2"
  verify_bundle "$app" "$bundle" BlurtiOS
  verify_bundle "$app/PlugIns/BlurtKeyboard.appex" "$bundle.keyboard" BlurtKeyboard
  # The linked engine references AVCaptureDevice, so App Store processing
  # refuses an app without a camera purpose string, whether or not it asks.
  plutil -extract NSCameraUsageDescription raw "$app/Info.plist" >/dev/null \
    || die "ITMS-90683: $bundle needs NSCameraUsageDescription in $spec"
  # Check the complete set of products and groups. Export adds Apple's
  # distribution entitlements, but the ad hoc archive needs only App Groups.
  python3 -I - "$app" "$kind" "group.$bundle" <<'PY'
import pathlib, plistlib, subprocess, sys
app = pathlib.Path(sys.argv[1])
keyboard = app / "PlugIns/BlurtKeyboard.appex"
if list(app.parent.rglob("*.app")) != [app] or list(app.parent.rglob("*.appex")) != [keyboard]:
    sys.exit("error: unexpected TestFlight products")
groups = "com.apple.security.application-groups"
for product in (app, keyboard):
    data = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", product])
    permissions = plistlib.loads(data)
    if permissions.get(groups) != [sys.argv[3]] or permissions.get("get-task-allow", False) is not False:
        sys.exit(f"error: unexpected App Groups or debugging access in {product.name}")
    if sys.argv[2] == "archive" and set(permissions) != {groups}:
        sys.exit(f"error: unexpected archive entitlements in {product.name}")
PY
}

verify_archive() {
  local archive="$1/Blurt.xcarchive" app="$1/Blurt.xcarchive/Products/Applications/BlurtiOS.app"
  # The exporter follows the archive manifest. Require it to point at the
  # same app whose contents and signature we inspect.
  [ "$(plutil -extract ApplicationProperties.ApplicationPath raw "$archive/Info.plist")" = Applications/BlurtiOS.app ] \
    || die "unexpected application path in TestFlight archive"
  verify_app "$app" archive
  codesign --verify --strict "$app/PlugIns/BlurtKeyboard.appex"
  codesign --verify --strict "$app"
}

archive() {
  local derived="${BLURT_DERIVED_DATA:-$1/DerivedData}" path="$1/Blurt.xcarchive" sdk
  xcodebuild -version
  sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
  echo "iOS SDK $sdk"
  require_ios_sdk "iphoneos$sdk" "the selected Xcode"
  BLURT_TEAM="$team" ios_generate_project
  ios_resolve_packages "$derived"
  # Xcode insists on development profiles for App Groups during archive.
  # Build unsigned, then carry each target's generated entitlements into
  # distribution signing with an ad hoc signature, inside out.
  xcodebuild archive "${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOS \
    -configuration Release -destination generic/platform=iOS -derivedDataPath "$derived" \
    -archivePath "$path" -quiet CODE_SIGNING_ALLOWED=NO
  verify_ios_package_pins
  local app="$path/Products/Applications/BlurtiOS.app"
  codesign --force --sign - --entitlements App/BlurtiOS/BlurtKeyboard/BlurtKeyboard.entitlements \
    "$app/PlugIns/BlurtKeyboard.appex"
  codesign --force --sign - --entitlements App/BlurtiOS/BlurtiOS/BlurtiOS.entitlements "$app"
  verify_archive "$1"
}

require_main() {
  [ "${GITHUB_REF:-}" = refs/heads/main ] || die "TestFlight releases run only on main"
  [ "$(git rev-parse HEAD)" = "${GITHUB_SHA:?missing workflow SHA}" ] || die "checkout differs from workflow SHA"
  : "${GITHUB_STEP_SUMMARY:?missing job summary}"
  check_notes
}

# A rerun would execute the broken scripts at the original SHA. Verify the
# upload in the read-only job before requesting another deployment approval.
resume() {
  local run="$1" path sha uploaded_spec
  require_main
  [ "${GITHUB_EVENT_NAME:-}" = workflow_dispatch ] || die "resume needs a manual dispatch"
  [[ "$run" =~ ^[1-9][0-9]*$ ]] || die "expected a numeric TestFlight run ID"
  path="repos/${GITHUB_REPOSITORY:?missing repository}/actions/runs/$run"
  sha="$(gh api "$path" | jq -er '
    select(.path == ".github/workflows/testflight.yml" and .event == "push" and
      .head_branch == "main" and .status == "completed") | .head_sha')" \
    || die "expected a completed TestFlight push on main"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "invalid upload commit"
  git merge-base --is-ancestor "$sha" HEAD || die "upload commit is outside main"
  # Read both targets at the upload commit. Older runs also put these
  # numbers in the job name, while new ones have a stable label.
  uploaded_spec="$(git show "$sha:$spec")"
  [ "$(pair CFBundleVersion <<<"$uploaded_spec")" = "$build" ] || die "build changed since upload"
  [ "$(pair CFBundleShortVersionString <<<"$uploaded_spec")" = "$version" ] || die "version changed since upload"
  gh api "$path/jobs?filter=all&per_page=100" | jq -e --arg sha "$sha" --arg legacy "TestFlight $version ($build)" '
    any(.jobs[]; .head_sha == $sha and .conclusion == "success" and
      (.name == "Upload to TestFlight" or .name == $legacy))' >/dev/null \
    || die "no successful upload of $version ($build) in run $run"
  git diff --quiet "$sha" HEAD -- "$notes" || die "release notes changed since upload"
  if git show-ref --verify --quiet "refs/tags/$tag"; then die "$tag already exists"; fi
  echo "resume_sha=$sha"
}

require_release_commit() {
  require_main
  case "${GITHUB_EVENT_NAME:-}" in
    push) release_sha="$GITHUB_SHA" ;;
    workflow_dispatch)
      [[ "${RESUME_SHA:-}" =~ ^[0-9a-f]{40}$ ]] || die "missing verified upload commit"
      release_sha="$RESUME_SHA"
      ;;
    *) die "unexpected TestFlight event" ;;
  esac
}

prepare_key() {
  require_release_commit
  : "${ASC_KEY_ID:?missing ASC_KEY_ID}" "${ASC_ISSUER_ID:?missing ASC_ISSUER_ID}" "${ASC_KEY_P8_BASE64:?missing ASC_KEY_P8_BASE64}"
  [[ "$ASC_KEY_ID" =~ ^[A-Z0-9]+$ ]] || die "invalid App Store Connect key ID"
  umask 077
  key="$(mktemp -d "$1/key.XXXXXX")/AuthKey_$ASC_KEY_ID.p8"
  trap 'rm -f "$key"; rmdir "$(dirname "$key")"' EXIT
  printf '%s' "$ASC_KEY_P8_BASE64" | base64 -d >"$key"
  unset ASC_KEY_P8_BASE64
}

require_processed() {
  if grep -Eq '(BUILD|IMPORT)-STATUS:[[:space:]]*FAILED' "$1"; then
    die "App Store Connect refused TestFlight $version ($build) in processing — see PROCESSING-ERRORS above"
  fi
}

upload() {
  [ "${GITHUB_EVENT_NAME:-}" = push ] || die "only a push can upload a build"
  local dir="$1" options="$1/ExportOptions.plist"
  # The archive came from another runner. Re-check both products on this
  # machine before decoding the key or giving the archive to the exporter.
  verify_archive "$dir"
  prepare_key "$dir"

  plutil -create xml1 "$options"
  plutil -insert method -string app-store-connect "$options"
  plutil -insert destination -string export "$options"
  plutil -insert teamID -string "$team" "$options"
  plutil -insert signingStyle -string automatic "$options"
  plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
  xcodebuild -exportArchive -archivePath "$dir/Blurt.xcarchive" -exportPath "$dir/export" \
    -exportOptionsPlist "$options" -allowProvisioningUpdates \
    -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"

  # Verify the exact payload going to Apple, including the embedded keyboard.
  local ipas=("$dir"/export/*.ipa)
  [ "${#ipas[@]}" = 1 ] && [ -f "${ipas[0]}" ] || die "expected exactly one exported IPA"
  ditto -x -k "${ipas[0]}" "$dir/check"
  local app="$dir/check/Payload/BlurtiOS.app"
  verify_app "$app" export
  codesign --verify --deep --strict "$app"
  # altool exits 0 when Apple receives the package and then refuses it in
  # processing, so read the status it prints (build 17, ITMS-90683).
  local log="$dir/altool.log"
  xcrun altool --upload-package "${ipas[0]}" --wait \
    --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$key" 2>&1 | tee "$log"
  require_processed "$log"
  echo "Processed TestFlight $version ($build). Check automatic distribution in App Store Connect." >>"$GITHUB_STEP_SUMMARY"
}

external() {
  prepare_key "${RUNNER_TEMP:?missing runner temp directory}"
  # shellcheck source=scripts/testflight-external.sh
  source scripts/testflight-external.sh
  distribute_external "$key" "$bundle" "$version" "$build" "$invite" "$notes"
}

prerelease() {
  require_release_commit
  local url
  if git show-ref --verify --quiet "refs/tags/$tag"; then
    # A retry after GitHub accepted the request must never move an existing
    # tag or convert a different release into a TestFlight announcement.
    [ "$(git rev-parse "refs/tags/$tag^{commit}")" = "$release_sha" ] || die "$tag points to another commit"
    url="$(gh release view "$tag" --json isPrerelease,isDraft,url \
      --jq 'select(.isPrerelease and (.isDraft | not)) | .url')"
    [ -n "$url" ] || die "$tag is not a published prerelease"
  else
    # Lead with the invite so it survives a shortened Slack preview.
    # The Mac appcast and DMG depend on /releases/latest.
    url="$({
      printf 'Install Blurt on iPhone or iPad with TestFlight → %s\n\n' "$invite"
      printf 'External testers may see the previous build until Apple approves this one.\n\n'
      release_notes_body <"$notes"
    } | gh release create "$tag" --target "$release_sha" --prerelease --latest=false \
      --title "Blurt for iOS $version (TestFlight build $build)" --notes-file -)"
  fi
  echo "TestFlight prerelease: $url" | tee -a "$GITHUB_STEP_SUMMARY"
}

case "${1:-}" in
  bump) bump "${2:-}" ;;
  resolve) resolve "${2:?expected previous commit}" ;;
  resume) resume "${2:?expected original upload run ID}" ;;
  archive) archive "${2:?expected output directory}" ;;
  verify) verify_archive "${2:?expected archive directory}" ;;
  upload) upload "${2:?expected archive directory}" ;;
  require-processed) require_processed "${2:?expected altool log}" ;;
  external) external ;;
  prerelease) prerelease ;;
  *) die "usage: $0 bump [BUILD] | resolve BEFORE | resume RUN_ID | archive DIR | verify DIR | upload DIR | external | prerelease" ;;
esac
