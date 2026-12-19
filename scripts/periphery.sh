#!/bin/bash
# Homebrew is retiring Periphery's archived open-source formula. Keep the
# same release on developers' Macs and CI, including its libIndexStore.
set -euo pipefail

version=3.8.0
sha256=07d4e286e31dd79164df39097e0b59f533c94badbe18158464a455ea88a166d7
cache="${XDG_CACHE_HOME:-$HOME/Library/Caches}/blurt"
archive="periphery-$version.zip"
mkdir -p "$cache"
dir="$(mktemp -d "$cache/periphery.XXXXXX")"
trap 'rm -rf "$dir"' EXIT

# Verify a private copy on every run. Only a verified download enters the
# cache, so an interrupted bootstrap cannot poison the next offline scan.
if [ -f "$cache/$archive" ]; then
  cp "$cache/$archive" "$dir/$archive"
else
  curl -q --proto '=https' -fsSL --retry 3 -o "$dir/$archive" \
    "https://github.com/peripheryapp/periphery/releases/download/$version/$archive"
fi
(cd "$dir" && echo "$sha256  $archive" | shasum -a 256 -c -)
unzip -q "$dir/$archive" -d "$dir"
if [ ! -f "$cache/$archive" ]; then mv "$dir/$archive" "$cache/$archive"; fi
"$dir/periphery" "$@"
