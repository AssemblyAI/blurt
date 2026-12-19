#!/bin/bash
# One reviewed project generator for CI and both unsigned release builds.
# Check the upstream xcodegen.zip digest before extracting even the presets.
set -euo pipefail

version=2.49.1
sha256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
dir="$(mktemp -d "${RUNNER_TEMP:?missing runner temp}/xcodegen.XXXXXX")"
cd "$dir"
curl -q --proto '=https' -fsSL --retry 3 -o xcodegen.zip \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$sha256  xcodegen.zip" | shasum -a 256 -c -
unzip -q xcodegen.zip
"$dir/xcodegen/bin/xcodegen" --version
echo "$dir/xcodegen/bin" >>"${GITHUB_PATH:?missing Actions path file}"
