#!/usr/bin/env bash
# TestFlight workflow steps. Only "upload" uses Apple credentials.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=scripts/release-lib.sh
source scripts/release-lib.sh
# shellcheck source=scripts/ios-lib.sh
source scripts/ios-lib.sh

spec=App/BlurtiOS/project.yml
team=B2VQF7Q2QY
bundle=com.assemblyai.blurt.iphone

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

bump() {
  local next="${1:-$((build + 1))}"
  valid_build "$next"
  [ "$next" -gt "$build" ] || die "build $next must be higher than $build"
  require_clean_tree "bumping TestFlight"
  sed -i.bak -E "s/^([[:space:]]*CFBundleVersion:[[:space:]]*)\"$build\"/\\1\"$next\"/" "$spec"
  [ "$(pair CFBundleVersion <"$spec")" = "$next" ] || die "build edit failed"
  rm -f "$spec.bak"
  git commit -m "chore(ios): bump TestFlight build to $next" -- "$spec" >&2
  echo "$next"
}

resolve() {
  local previous
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] || die "missing previous commit"
  previous="$(git show "$1:$spec" | pair CFBundleVersion)"
  valid_build "$previous"
  [ "$build" -ge "$previous" ] || die "TestFlight build decreased from $previous to $build"
  if [ "$build" -gt "$previous" ]; then
    echo "build=$build"
    echo "version=$version"
  fi
}

verify_bundle() {
  local path="$1" id="$2" plist="$1/Info.plist"
  [ "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$id" ] || die "unexpected bundle at $path"
  [ "$(plutil -extract CFBundleVersion raw "$plist")" = "$build" ] || die "wrong build in $id"
  [ "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$version" ] || die "wrong version in $id"
  codesign -d --entitlements - --xml "$path" | plutil -extract 'com\.apple\.security\.application-groups.0' raw - \
    | grep -Fx "group.$bundle" >/dev/null || die "wrong App Group in $id"
}

verify_app() {
  verify_bundle "$1" "$bundle"
  verify_bundle "$1/PlugIns/BlurtKeyboard.appex" "$bundle.keyboard"
}

archive() {
  local derived="$1/DerivedData" path="$1/Blurt.xcarchive"
  BLURT_TEAM="$team" ios_generate_project
  ios_resolve_packages "$derived"
  # Xcode insists on development profiles for App Groups during archive.
  # Build unsigned, then carry each target's generated entitlements into
  # distribution signing with an ad hoc signature, inside out.
  xcodebuild archive -project App/BlurtiOS/BlurtiOS.xcodeproj -scheme BlurtiOS \
    -configuration Release -destination generic/platform=iOS -derivedDataPath "$derived" \
    -archivePath "$path" -disableAutomaticPackageResolution -quiet CODE_SIGNING_ALLOWED=NO
  local app="$path/Products/Applications/BlurtiOS.app"
  codesign --force --sign - --entitlements App/BlurtiOS/BlurtKeyboard/BlurtKeyboard.entitlements \
    "$app/PlugIns/BlurtKeyboard.appex"
  codesign --force --sign - --entitlements App/BlurtiOS/BlurtiOS/BlurtiOS.entitlements "$app"
  verify_app "$app"
}

upload() {
  local dir="$1" options="$1/ExportOptions.plist"
  [ "${GITHUB_REF:-}" = refs/heads/main ] && [ "${GITHUB_EVENT_NAME:-}" = push ] \
    || die "upload runs only on a push to main"
  [ "$(git rev-parse HEAD)" = "${GITHUB_SHA:?missing release SHA}" ] || die "checkout differs from release SHA"
  : "${GITHUB_STEP_SUMMARY:?missing job summary}"
  : "${ASC_KEY_ID:?missing ASC_KEY_ID}" "${ASC_ISSUER_ID:?missing ASC_ISSUER_ID}" "${ASC_KEY_P8_BASE64:?missing ASC_KEY_P8_BASE64}"
  [[ "$ASC_KEY_ID" =~ ^[A-Z0-9]+$ ]] || die "invalid App Store Connect key ID"
  umask 077
  key="$(mktemp -d "$dir/key.XXXXXX")/AuthKey_$ASC_KEY_ID.p8"
  trap 'rm -f "$key"' EXIT
  printf '%s' "$ASC_KEY_P8_BASE64" | base64 -D >"$key"
  unset ASC_KEY_P8_BASE64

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
  verify_app "$app"
  codesign --verify --deep --strict "$app"
  xcrun altool --upload-package "${ipas[0]}" --wait \
    --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$key"
  echo "Processed TestFlight $version ($build). Check automatic distribution in App Store Connect." >>"$GITHUB_STEP_SUMMARY"
}

case "${1:-}" in
  bump) bump "${2:-}" ;;
  resolve) resolve "${2:?expected previous commit}" ;;
  archive) archive "${2:?expected output directory}" ;;
  upload) upload "${2:?expected archive directory}" ;;
  *) die "usage: $0 bump [BUILD] | resolve BEFORE | archive DIR | upload DIR" ;;
esac
