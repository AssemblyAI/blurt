#!/bin/bash
# Build the Mac app without opening a keychain or signing with Developer ID.
# The signing job takes only the contents of unsigned/, never DerivedData.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$REPO_ROOT/App/Blurt"
BUILD_ROOT="$REPO_ROOT/build/release"
DERIVED="$BUILD_ROOT/derived"
UNSIGNED="$BUILD_ROOT/unsigned"

# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"
CHANNEL="${1:?expected release or staging}"
FEED_URL="$(sparkle_feed_url "$CHANNEL")"
VERSION="$(require_project_version "$APP_DIR/project.yml")"
require_tools xcodegen xcodebuild
pretty_xcodebuild

step "Generate and resolve the release project"
"$REPO_ROOT/scripts/check-package-pins.sh"
generate_mac_project
rm -rf "$DERIVED" "$UNSIGNED"
mkdir -p "$UNSIGNED"
xcodebuild -resolvePackageDependencies -disableAutomaticPackageResolution -project "$APP_DIR/Blurt.xcodeproj" -scheme Blurt \
  -derivedDataPath "$DERIVED" | "${PRETTY[@]}"
verify_mac_package_pins

step "Build unsigned Release"
xcodebuild \
  -project "$APP_DIR/Blurt.xcodeproj" \
  -scheme Blurt \
  -configuration Release \
  -disableAutomaticPackageResolution \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  BLURT_SPARKLE_FEED_URL="$FEED_URL" \
  build | "${PRETTY[@]}"

PINS_RESOLVED="$(verify_mac_package_pins)"
SIGN_UPDATE="$(sparkle_signer "$DERIVED")"
cp "$SIGN_UPDATE" "$UNSIGNED/sign_update"
cp "$APP_DIR/Blurt/Blurt.entitlements" "$UNSIGNED/"
cp "$APP_DIR/Blurt.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" "$UNSIGNED/"
cp -R "$DERIVED/Build/Products/Release/"{Blurt.app,Blurt.app.dSYM} "$UNSIGNED/"

# Record the toolchain on the machine that actually compiled the app.
{
  echo "Blurt $VERSION"
  echo "channel:      $CHANNEL"
  echo "built:        $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "git:          $(git -C "$REPO_ROOT" rev-parse HEAD) ($(git -C "$REPO_ROOT" rev-parse --short HEAD))"
  echo "xcode:        $(xcodebuild -version | tr '\n' ' ')"
  echo "xcodegen:     $(xcodegen --version)"
  echo "swift:        $(swift --version 2>/dev/null | head -1)"
  echo "macos sdk:    $(xcrun --sdk macosx --show-sdk-version) ($(xcrun --sdk macosx --show-sdk-build-version))"
  echo
  echo "packages (this build's resolution, equal to tools/swift-pins/Package.resolved):"
  echo "  ${PINS_RESOLVED//$'\n'/$'\n'  }"
} >"$UNSIGNED/build-info.txt"
info "unsigned release inputs: $UNSIGNED"
