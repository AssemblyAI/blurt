#!/bin/bash
# The xcode-27 runner defaults to an older SDK. Keep the Mac and iOS CI builds
# and signed releases on the same reviewed Xcode without changing the host.
set -euo pipefail

export DEVELOPER_DIR=/Applications/Xcode_27.3.app/Contents/Developer
xcodebuild -version
swift --version
mac_sdk="$(xcrun --sdk macosx --show-sdk-version)"
ios_sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
echo "macOS SDK $mac_sdk; iOS SDK $ios_sdk"
[ "$mac_sdk" = 27.3 ] || {
  echo "error: expected the macOS 27.3 SDK in $DEVELOPER_DIR" >&2
  exit 1
}
[ "$ios_sdk" = 27.3 ] || {
  echo "error: expected the iOS 27.3 SDK in $DEVELOPER_DIR" >&2
  exit 1
}
echo "DEVELOPER_DIR=$DEVELOPER_DIR" >>"${GITHUB_ENV:?missing GitHub Actions environment file}"
