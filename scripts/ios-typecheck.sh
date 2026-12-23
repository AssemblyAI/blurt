#!/bin/bash
# Typecheck the iPhone app and its keyboard on a Mac that has no iOS SDK.
#
# The Command Line Tools ship no iOS SDK, but their macOS SDK carries the Mac
# Catalyst frameworks (UIKit, SwiftUI and AVFAudio built for iOS-on-Mac). That
# is the closest stand-in for iOS an Xcode-less Mac has: `os(iOS)` is true, the
# engine builds in its iOS shape, and the Swift 6 isolation errors the iPhone
# targets can hit surface here with the same wording CI's `ios-build` job
# prints. Each target is checked with the flags its project.yml sets — warnings
# are errors, and every declaration defaults to the main actor.
#
# What it cannot see: APIs that differ between Catalyst and iOS proper, code
# signing, linking, the generated project itself, and any module that imports
# KeyboardKit (a binary package with no Catalyst slice; those are skipped with
# a note). CI stays the authority; this is the fast local loop for the
# App/BlurtiOS sources. The unit tests (`@testable import`) need the real
# build: scripts/ios-test.sh.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun --show-sdk-path)"
CATALYST="$SDK/System/iOSSupport"
if [ ! -d "$CATALYST/System/Library/Frameworks/UIKit.framework" ]; then
  echo "ios-typecheck: no Mac Catalyst frameworks under $SDK" >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The 26.0 is the deployment target App/BlurtiOS/project.yml sets.
TARGET=arm64-apple-ios26.0-macabi
COMMON=(
  -target "$TARGET" -sdk "$SDK"
  -F "$CATALYST/System/Library/Frameworks" -I "$CATALYST/usr/include"
  -swift-version 6 -parse-as-library
)

# Package.swift's `strictSettings`, as swiftc flags: the iOS-only branches of
# the engine answer to the same checks as the macOS ones `swift build` sees.
# Keep the two lists in step.
ENGINE_FLAGS=(
  -enable-upcoming-feature ExistentialAny
  -enable-upcoming-feature MemberImportVisibility
  -enable-upcoming-feature InternalImportsByDefault
  -enable-upcoming-feature InferIsolatedConformances
  -enable-upcoming-feature ImmutableWeakCaptures
  -strict-memory-safety -warnings-as-errors -require-explicit-sendable
  # One package name for the three modules, as SwiftPM gives them, so the
  # engine's `package` API reaches the provider package (BlurtAssemblyAI).
  -package-name BlurtEnginePackage
)

# The AssemblyAI SDK and the engine stand alone: neither imports the other.
echo "AssemblyAI → $TARGET"
find "$REPO_ROOT/Sources/AssemblyAI" -name '*.swift' -print0 \
  | xargs -0 xcrun swiftc "${COMMON[@]}" "${ENGINE_FLAGS[@]}" -module-name AssemblyAI \
    -emit-module -emit-module-path "$WORK/AssemblyAI.swiftmodule"

echo "BlurtEngine → $TARGET"
find "$REPO_ROOT/Sources/BlurtEngine" -name '*.swift' -print0 \
  | xargs -0 xcrun swiftc "${COMMON[@]}" "${ENGINE_FLAGS[@]}" -module-name BlurtEngine \
    -emit-module -emit-module-path "$WORK/BlurtEngine.swiftmodule"

# The provider package joins them: it imports both.
echo "BlurtAssemblyAI → $TARGET"
find "$REPO_ROOT/Sources/BlurtAssemblyAI" -name '*.swift' -print0 \
  | xargs -0 xcrun swiftc "${COMMON[@]}" "${ENGINE_FLAGS[@]}" -I "$WORK" -module-name BlurtAssemblyAI \
    -emit-module -emit-module-path "$WORK/BlurtAssemblyAI.swiftmodule"

IOS="$REPO_ROOT/App/BlurtiOS"
# project.yml's SWIFT_PACKAGE_NAME and Swift 6.2 strictness flags, so
# BlurtiOSCore's `package` API and strict checks match the real build.
IOS_FLAGS=(
  "${COMMON[@]}" -I "$WORK" -warnings-as-errors -package-name BlurtiOS
  -Xfrontend -default-isolation -Xfrontend MainActor
  -enable-upcoming-feature ExistentialAny
  -enable-upcoming-feature MemberImportVisibility
  -enable-upcoming-feature InternalImportsByDefault
  -enable-upcoming-feature InferIsolatedConformances
  -enable-upcoming-feature ImmutableWeakCaptures
  -strict-memory-safety
)
TARGET_FLAGS=("${IOS_FLAGS[@]}" -typecheck)

# The logic both targets link: emitted, not just checked, so they import it.
# Extension-safe, since the keyboard links it (APPLICATION_EXTENSION_API_ONLY).
echo "BlurtiOSCore"
xcrun swiftc "${IOS_FLAGS[@]}" -application-extension -D DEBUG -Xcc -DACCELERATE_NEW_LAPACK -module-name BlurtiOSCore \
  -emit-module -emit-module-path "$WORK/BlurtiOSCore.swiftmodule" "$IOS"/BlurtiOSCore/*.swift

# The component library both targets link, emitted the same way and just as
# extension-safe.
echo "BlurtDesign"
xcrun swiftc "${IOS_FLAGS[@]}" -application-extension -module-name BlurtDesign \
  -emit-module -emit-module-path "$WORK/BlurtDesign.swiftmodule" "$IOS"/BlurtDesign/*.swift

# The app target (CI builds Debug, so `#if DEBUG` code is checked too).
echo "BlurtiOS"
APP_FILES=(
  "$IOS"/BlurtiOS/Sources/*.swift
  "$REPO_ROOT"/App/Shared/AccountOperation.swift
  "$REPO_ROOT"/App/Shared/AppStorage+SettingSwitch.swift
  "$REPO_ROOT"/App/Shared/ToolbarContent+Transcript.swift
  "$REPO_ROOT"/App/Shared/DictationActivity.swift
  "$REPO_ROOT"/App/Blurt/Blurt/SoundPackCatalog.swift
  "$REPO_ROOT"/App/Blurt/Blurt/CuePair.swift
  "$REPO_ROOT"/App/Blurt/Blurt/Wizard/Steps/AccountSignIn.swift
  "$REPO_ROOT"/App/Blurt/Blurt/Wizard/Steps/ResumeOnce.swift
)
xcrun swiftc "${TARGET_FLAGS[@]}" -D DEBUG -module-name BlurtiOS "${APP_FILES[@]}"

echo "BlurtKeyboard"
xcrun swiftc "${TARGET_FLAGS[@]}" -application-extension -D DEBUG -module-name BlurtKeyboard \
  "$IOS"/BlurtKeyboard/Sources/*.swift \
  "$REPO_ROOT"/App/Blurt/Blurt/SoundPackCatalog.swift \
  "$REPO_ROOT"/App/Shared/DictationActivity.swift

echo "ios-typecheck: ok"
