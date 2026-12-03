#!/usr/bin/env bash
# Installs one pinned XcodeGen release, verified by checksum, for CI.
#
#   scripts/install-xcodegen.sh [PREFIX]   default: $RUNNER_TEMP/xcodegen
#
# Why not Homebrew: its formula tracks XcodeGen's latest release, so which
# version a job got depended on the runner image's Homebrew index. XcodeGen
# 2.49.0 changed how static frameworks link (`requiresObjCLinking` on by
# default), and every iOS job on the image that resolved it failed with
# thousands of duplicate symbols while jobs on the previous image passed. A
# generator release is a change to every generated project, so it lands as a
# reviewed diff here, never with a runner image.
#
# It fetches the release's own `xcodegen.zip` (the binary plus the
# SettingPresets it reads at run time), checks the SHA-256 below, and unpacks it
# under PREFIX. Under GitHub Actions it also puts PREFIX/bin first on PATH for
# the job's later steps, ahead of any Homebrew copy `brew bundle` installed.
#
# To move: change XCODEGEN_VERSION and XCODEGEN_SHA256 together; the digest is
# `shasum -a 256` of that release's xcodegen.zip. Local machines still take
# XcodeGen from the Brewfile.
set -euo pipefail

XCODEGEN_VERSION="2.49.0"
XCODEGEN_SHA256="ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53"
URL="https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"
PREFIX="${1:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/xcodegen}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL --retry 3 -o "$work/xcodegen.zip" "$URL"
actual="$(shasum -a 256 "$work/xcodegen.zip" | cut -d' ' -f1)"
if [ "$actual" != "$XCODEGEN_SHA256" ]; then
  echo "install-xcodegen: checksum mismatch for $URL" >&2
  echo "  expected $XCODEGEN_SHA256" >&2
  echo "  got      $actual" >&2
  exit 1
fi

unzip -q "$work/xcodegen.zip" -d "$work"
rm -rf "$PREFIX"
mkdir -p "$PREFIX"
cp -R "$work/xcodegen/bin" "$work/xcodegen/share" "$PREFIX/"

if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$PREFIX/bin" >>"$GITHUB_PATH"
fi
echo "install-xcodegen: XcodeGen $("$PREFIX/bin/xcodegen" --version 2>/dev/null || echo "$XCODEGEN_VERSION") in $PREFIX/bin"
