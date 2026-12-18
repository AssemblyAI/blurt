#!/bin/bash
# The apps' remote Swift packages resolve to the commits this repository reviewed.
#
# Each app pins its packages by version in project.yml (`exactVersion:`), and a
# version is a git tag, which its owner can move. Neither app's project is
# committed, so neither is the Package.resolved Xcode writes into it: on a fresh
# runner a moved tag would resolve to new code with nothing to compare it to.
# tools/swift-pins holds the lockfile instead — a manifest restating the pins and
# the Package.resolved `swift package resolve` wrote for it, commit hashes
# included. A package's binary checksums live in its own Package.swift, so
# fixing the commit fixes those too.
#
# Usage:
#   check-package-pins.sh                    every project.yml, the manifest and
#                                            the lockfile name the same packages
#                                            at the same versions (check.sh)
#   check-package-pins.sh --resolved FILE    every pin in FILE, a Package.resolved
#                                            Xcode just wrote, is the lockfile's:
#                                            same URL, version and commit
#   check-package-pins.sh --self-test        both modes against known inputs
#
# BLURT_PINS_ROOT stands in for the repository root (the self-test's fixtures).

set -euo pipefail

REPO_ROOT="${BLURT_PINS_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

self_test() {
  local self="$0" tmp failed=0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-pins.XXXXXX")"
  # shellcheck disable=SC2064  # expand now: tmp is local to this function
  trap "rm -rf '$tmp'" EXIT
  mkdir -p "$tmp/App/One" "$tmp/tools/swift-pins"
  local rev=0123456789abcdef0123456789abcdef01234567
  fixture() { # VERSION-IN-PROJECT VERSION-IN-MANIFEST VERSION-IN-LOCKFILE
    printf 'packages:\n  Engine:\n    path: ../..\n  Dep:\n    url: https://example.com/o/Dep.git\n    exactVersion: %s\ntargets:\n' "$1" \
      >"$tmp/App/One/project.yml"
    printf '.package(url: "https://example.com/o/Dep.git", exact: "%s"),\n' "$2" >"$tmp/tools/swift-pins/Package.swift"
    resolved "$3" "$rev" >"$tmp/tools/swift-pins/Package.resolved"
  }
  resolved() { # VERSION REVISION [LOCATION]
    printf '{"pins":[{"identity":"dep","kind":"remoteSourceControl","location":"%s","state":{"revision":"%s","version":"%s"}}],"version":3}\n' \
      "${3:-https://example.com/o/Dep.git}" "$2" "$1"
  }
  expect() { # pass|fail LABEL ARGS...
    local want="$1" label="$2" got=pass
    shift 2
    BLURT_PINS_ROOT="$tmp" bash "$self" "$@" >/dev/null 2>&1 || got=fail
    [ "$got" = "$want" ] && return 0
    echo "self-test: $label: expected $want, got $got" >&2
    failed=1
  }

  fixture 1.2.3 1.2.3 1.2.3
  expect pass "three files in agreement"
  resolved 1.2.3 "$rev" https://example.com/o/Dep >"$tmp/xcode.resolved"
  expect pass "a resolution at the locked commit, URL without .git" --resolved "$tmp/xcode.resolved"
  resolved 1.2.3 "${rev/0123/ffff}" >"$tmp/xcode.resolved"
  expect fail "a tag that moved to another commit" --resolved "$tmp/xcode.resolved"
  resolved 1.2.4 "$rev" >"$tmp/xcode.resolved"
  expect fail "a resolution at another version" --resolved "$tmp/xcode.resolved"
  resolved 1.2.3 "$rev" https://example.com/other/Dep.git >"$tmp/xcode.resolved"
  expect fail "a package from another URL" --resolved "$tmp/xcode.resolved"
  echo '{"pins":[],"version":3}' >"$tmp/xcode.resolved"
  expect fail "a resolution with no pins" --resolved "$tmp/xcode.resolved"
  expect fail "a Package.resolved that is not there" --resolved "$tmp/missing.resolved"
  fixture 1.2.4 1.2.3 1.2.3
  expect fail "project.yml ahead of the lockfile"
  fixture 1.2.3 1.2.4 1.2.4
  expect fail "the lockfile ahead of project.yml (a Dependabot bump)"
  fixture 1.2.3 1.2.3 1.2.4
  expect fail "a lockfile not re-resolved after a manifest edit"
  fixture 1.2.3 1.2.3 1.2.3
  resolved 1.2.3 main >"$tmp/tools/swift-pins/Package.resolved"
  expect fail "a lockfile pin without a full commit hash"

  [ "$failed" -eq 0 ] || exit 1
  echo "check-package-pins self-test: ok"
}

MODE=static
RESOLVED=""
case "${1:-}" in
  "") ;;
  --self-test)
    self_test
    exit 0
    ;;
  --resolved)
    MODE=resolved
    RESOLVED="${2:?check-package-pins.sh --resolved needs the path of a Package.resolved}"
    ;;
  *)
    echo "usage: check-package-pins.sh [--resolved FILE | --self-test]" >&2
    exit 2
    ;;
esac

python3 - "$MODE" "$REPO_ROOT" "$RESOLVED" <<'PY'
import glob
import json
import os
import re
import sys

mode, root, resolved_path = sys.argv[1:4]
LOCK_DIR = "tools/swift-pins"
errors = []


def key(url):
    """One spelling per repository: Xcode and SwiftPM differ on case and `.git`."""
    url = url.strip().lower().rstrip("/")
    return url[:-4] if url.endswith(".git") else url


def read_pins(path):
    with open(path, encoding="utf-8") as handle:
        return {
            key(pin["location"]): (pin["state"].get("version"), pin["state"].get("revision"))
            for pin in json.load(handle)["pins"]
        }


def fail():
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    print(
        f"  {LOCK_DIR}/Package.swift says how the lockfile is moved; a tag that moved upstream is not\n"
        "  a reason to move it: find out why before trusting the new commit.",
        file=sys.stderr,
    )
    sys.exit(1)


lock = read_pins(os.path.join(root, LOCK_DIR, "Package.resolved"))

if mode == "resolved":
    if not os.path.isfile(resolved_path):
        errors.append(f"no Package.resolved at {resolved_path}: nothing shows what the build resolved")
        fail()
    got = read_pins(resolved_path)
    if not got:
        errors.append(f"{resolved_path} lists no packages")
    for url, (version, revision) in sorted(got.items()):
        if url not in lock:
            errors.append(f"{url} was resolved but is not in {LOCK_DIR}/Package.resolved")
        elif (version, revision) != lock[url]:
            want_version, want_revision = lock[url]
            errors.append(
                f"{url} resolved to {version} at {revision}; "
                f"{LOCK_DIR}/Package.resolved has {want_version} at {want_revision}"
            )
        else:
            print(f"resolved: {url} {version} {revision[:12]} (as locked)")
    if errors:
        fail()
    sys.exit(0)

# Static: three statements of the same pins.
specs = {}
for spec in sorted(glob.glob(os.path.join(root, "App", "*", "project.yml"))):
    name = os.path.relpath(spec, root)
    with open(spec, encoding="utf-8") as handle:
        lines = handle.read().splitlines()
    # check.sh's dependency guard holds the shape: `exactVersion:` on the line
    # after every `url:` of the packages block.
    for line, following in zip(lines, lines[1:]):
        url = re.match(r"\s+url:\s*(\S+)\s*$", line)
        version = re.match(r"\s+exactVersion:\s*(\S+)\s*$", following)
        if url and version:
            specs[key(url.group(1))] = (version.group(1), name)

with open(os.path.join(root, LOCK_DIR, "Package.swift"), encoding="utf-8") as handle:
    manifest = {
        key(url): version
        for url, version in re.findall(r'\.package\(\s*url:\s*"([^"]+)",\s*exact:\s*"([^"]+)"\s*\)', handle.read())
    }

for url, (version, name) in sorted(specs.items()):
    if manifest.get(url) != version:
        errors.append(f"{name} pins {url} at {version}; {LOCK_DIR}/Package.swift has {manifest.get(url, 'no entry')}")
for url, version in sorted(manifest.items()):
    if url not in specs:
        errors.append(f"{LOCK_DIR}/Package.swift lists {url}, which no App/*/project.yml declares")
    locked = lock.get(url, (None, None))[0]
    if locked != version:
        errors.append(
            f"{LOCK_DIR}/Package.swift pins {url} at {version}; Package.resolved has {locked or 'no pin'} "
            f"(run `swift package resolve` in {LOCK_DIR})"
        )
for url, (version, revision) in sorted(lock.items()):
    if url not in manifest:
        errors.append(f"{LOCK_DIR}/Package.resolved pins {url}, which its Package.swift does not list")
    if not re.fullmatch(r"[0-9a-f]{40}", revision or ""):
        errors.append(f"{LOCK_DIR}/Package.resolved pins {url} without a full commit hash")
if not specs:
    errors.append("no remote package found in any App/*/project.yml")
if errors:
    fail()
print(f"package pins: {len(lock)} remote packages locked to a commit in {LOCK_DIR}/Package.resolved, as project.yml pins them")
PY
