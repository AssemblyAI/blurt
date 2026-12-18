#!/usr/bin/env bash
# Install the two third-party tools a release build runs — XcodeGen and
# create-dmg — at pinned versions, each checked against a SHA-256 recorded here,
# into the prefix given as $1 (`<prefix>/bin` is what goes on PATH).
#
# The release workflow's build job uses this instead of Homebrew. That job holds
# the Developer ID key, the notary credential and the Sparkle key, and `brew
# install` there ran whatever each formula's newest version was that day, with
# the rest of the Brewfile (node, uv, the linters) beside it. Here the job runs
# exactly two downloads, and a changed byte in either fails it before anything
# is signed.
#
# To move a pin: change the version and the digest together, in one reviewed
# commit. Take the digest from a download you made yourself (`shasum -a 256`),
# and for create-dmg check it against Homebrew's formula, which pins the same
# archive.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"

# The release's own zip: bin/xcodegen and the share/xcodegen presets it reads.
readonly XCODEGEN_VERSION="2.49.1"
readonly XCODEGEN_URL="https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
readonly XCODEGEN_SHA256="85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b"

# The tag's source archive: the create-dmg script and its support/ directory.
readonly CREATE_DMG_VERSION="1.3.0"
readonly CREATE_DMG_URL="https://github.com/create-dmg/create-dmg/archive/refs/tags/v$CREATE_DMG_VERSION.tar.gz"
readonly CREATE_DMG_SHA256="c50d2bc97c3d6292642bac55f530d247eaf4bf65ee605f26b4caf339383e381c"

[ "$#" -eq 1 ] || {
  echo "usage: release-tools.sh <prefix>" >&2
  exit 2
}
PREFIX="$1"

require_tools curl shasum unzip tar awk

WORK="$(mktemp -d)" || die "mktemp failed"
trap 'rm -rf "$WORK"' EXIT

# Download $1 to $2, dying unless it is the file whose SHA-256 is $3.
fetch_pinned() {
  curl --fail --silent --show-error --location --proto '=https' --retry 3 --output "$2" "$1" \
    || die "could not download $1"
  require_sha256 "$2" "$3"
}

mkdir -p "$PREFIX/bin" "$PREFIX/share"

step "XcodeGen $XCODEGEN_VERSION"
fetch_pinned "$XCODEGEN_URL" "$WORK/xcodegen.zip" "$XCODEGEN_SHA256"
unzip -q "$WORK/xcodegen.zip" -d "$WORK"
# The layout the zip's own install.sh produces: the binary looks for its
# setting presets in ../share/xcodegen.
cp -R "$WORK/xcodegen/bin/." "$PREFIX/bin/"
cp -R "$WORK/xcodegen/share/." "$PREFIX/share/"

step "create-dmg $CREATE_DMG_VERSION"
fetch_pinned "$CREATE_DMG_URL" "$WORK/create-dmg.tar.gz" "$CREATE_DMG_SHA256"
tar -xzf "$WORK/create-dmg.tar.gz" -C "$WORK"
# The layout its Makefile installs: outside its repo, the script looks for
# support/ in ../share/create-dmg.
SRC="$WORK/create-dmg-$CREATE_DMG_VERSION"
mkdir -p "$PREFIX/share/create-dmg"
cp "$SRC/create-dmg" "$PREFIX/bin/create-dmg"
cp -R "$SRC/support" "$PREFIX/share/create-dmg/"
chmod +x "$PREFIX/bin/create-dmg" "$PREFIX/bin/xcodegen"

info "installed into $PREFIX/bin: xcodegen $XCODEGEN_VERSION, create-dmg $CREATE_DMG_VERSION"
