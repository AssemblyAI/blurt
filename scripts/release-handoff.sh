#!/bin/bash
# Preserve executable bits and framework symlinks between isolated Actions jobs.
# pack prints only the digest. Pass it via a job output, outside the archive.
set -euo pipefail

# shellcheck source=scripts/release-lib.sh
source "$(dirname "$0")/release-lib.sh"
op="${1:?expected pack or unpack}"
platform="${2:?expected mac or ios}"
dir="${3:?missing directory}"
file="${4:?missing tar path}"
case "$platform" in
  mac) inputs=(Blurt.app Blurt.app.dSYM Blurt.entitlements Package.resolved build-info.txt sign_update) ;;
  ios) inputs=(Blurt.xcarchive) ;;
  *) die "unknown build platform" ;;
esac

case "$op" in
  pack)
    COPYFILE_DISABLE=1 tar -cf "$file" -C "$dir" "${inputs[@]}"
    sha256_of_file "$file"
    ;;
  unpack)
    expected="${5:?missing build digest}"
    [[ "$expected" =~ ^[0-9a-f]{64}$ ]] && [ "$expected" = "$(sha256_of_file "$file")" ] \
      || die "unsigned build digest mismatch"
    # Extract into a new directory outside the checkout, never over existing
    # scripts or build products. Keep tar's default path protections enabled.
    mkdir -m 700 "$dir"
    COPYFILE_DISABLE=1 tar -xf "$file" -C "$dir" --no-same-owner
    # Only in-bundle relative links (e.g. Sparkle's Versions/Current) may
    # survive a copy into the staging area. Reject extras before signing.
    python3 -I - "$dir" "${inputs[@]}" <<'PY'
import os, pathlib, stat, sys

def fail(error):
    raise error

root = pathlib.Path(sys.argv[1])
if set(os.listdir(root)) != set(sys.argv[2:]):
    sys.exit("error: unexpected release inputs")

for directory, dirs, files in os.walk(root, onerror=fail):
    for name in dirs + files:
        path = pathlib.Path(directory) / name
        entry = path.lstat()
        mode = entry.st_mode
        if stat.S_ISLNK(mode):
            target = pathlib.Path(os.readlink(path))
            if path.parent == root or target.is_absolute() or ".." in target.parts:
                sys.exit("error: unsafe link in release inputs")
            path.resolve(strict=True)
        elif stat.S_ISREG(mode) and entry.st_nlink != 1:
            sys.exit("error: hard link in release inputs")
        elif not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)) or mode & 0o6000:
            sys.exit("error: unexpected file type or mode in release inputs")
PY
    ;;
  *) die "expected pack or unpack" ;;
esac
