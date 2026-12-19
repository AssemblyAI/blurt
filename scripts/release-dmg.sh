#!/bin/bash
# Package an app with the same Finder layout in CI and on a maintainer's Mac.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:?missing path to Blurt.app}"
version="${2:?missing version}"
dmg="${3:?missing output DMG}"
work="$(mktemp -d)"
mount="$work/volume"
image="$work/stage.asif"
mounted=false

cleanup() {
  if "$mounted"; then diskutil eject "$mount" >/dev/null || return 1; fi
  rm -f "$image"
  rmdir "$mount" "$work" 2>/dev/null || true
}
trap cleanup EXIT

# Creating directly from a directory drops .DS_Store. Populate a sparse
# volume first, allowing room for APFS metadata and rounding up the app size.
size_kb="$(du -sk "$app" | awk '{print $1}')"
diskutil image create blank --format ASIF --size "$((size_kb / 1024 + 128))m" \
  --volumeName "Blurt $version" "$image" >/dev/null
mkdir "$mount"
diskutil image attach --mountOptions nobrowse --mountPoint "$mount" "$image" >/dev/null
mounted=true
ditto "$app" "$mount/Blurt.app"
ln -s /Applications "$mount/Applications"
cp "$root/tools/dmg/FinderLayout" "$mount/.DS_Store"
diskutil eject "$mount" >/dev/null
mounted=false

diskutil image create from --format UDZO "$image" "$dmg" >/dev/null
hdiutil verify "$dmg" >/dev/null
