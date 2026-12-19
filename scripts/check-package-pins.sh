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
#   check-package-pins.sh --seed APP         write only that app's reviewed
#                                            pins into the generated project
#   check-package-pins.sh --resolved APP FILE
#                 FILE must contain exactly APP's remote packages, each with
#                 its reviewed identity, source kind, URL, version and commit.
#   check-package-pins.sh --self-test        all modes against known inputs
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
  expect pass "a resolution at the locked commit, URL without .git" --resolved One "$tmp/xcode.resolved"
  resolved 1.2.3 "${rev/0123/ffff}" >"$tmp/xcode.resolved"
  expect fail "a tag that moved to another commit" --resolved One "$tmp/xcode.resolved"
  resolved 1.2.4 "$rev" >"$tmp/xcode.resolved"
  expect fail "a resolution at another version" --resolved One "$tmp/xcode.resolved"
  resolved 1.2.3 "$rev" https://example.com/other/Dep.git >"$tmp/xcode.resolved"
  expect fail "a package from another URL" --resolved One "$tmp/xcode.resolved"
  echo '{"pins":[],"version":3}' >"$tmp/xcode.resolved"
  expect fail "a resolution with no pins" --resolved One "$tmp/xcode.resolved"
  expect fail "a Package.resolved that is not there" --resolved One "$tmp/missing.resolved"
  for bad in 's/"dep"/"other"/' 's/remoteSourceControl/registry/'; do
    resolved 1.2.3 "$rev" | sed "$bad" >"$tmp/xcode.resolved"
    expect fail "wrong identity or source kind: $bad" --resolved One "$tmp/xcode.resolved"
  done

  # Two apps, three pins, one shared lock. A subset of the lock is insufficient.
  mkdir -p "$tmp/App/Two"
  sed 's/Dep/Other/g;/^targets:/d' "$tmp/App/One/project.yml" >"$tmp/App/Two/project.yml"
  printf '  Extra:\n    url: https://example.com/o/Extra.git\n    exactVersion: 1.2.3\n' >>"$tmp/App/Two/project.yml"
  for dep in Other Extra; do
    printf '.package(url: "https://example.com/o/%s.git", exact: "1.2.3"),\n' "$dep" >>"$tmp/tools/swift-pins/Package.swift"
  done
  local pin other extra
  pin="$(resolved 1.2.3 "$rev" | sed 's/^.*\[\(.*\)\].*$/\1/')"
  other="$(echo "$pin" | sed 's/Dep/Other/g;s/dep/other/g')"
  extra="$(echo "$pin" | sed 's/Dep/Extra/g;s/dep/extra/g')"
  printf '{"pins":[%s,%s,%s]}\n' "$pin" "$other" "$extra" >"$tmp/tools/swift-pins/Package.resolved"
  printf '{"pins":[%s,%s]}\n' "$extra" "$other" >"$tmp/xcode.resolved"
  expect fail "missing generated project" --seed Two
  mkdir -p "$tmp/App/Two/Two.xcodeproj"
  local seed="$tmp/App/Two/Two.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  expect pass "initialize just the second project's pins" --seed Two
  expect pass "the generated file has exactly the two reviewed commits" --resolved Two "$seed"
  expect fail "seed the wrong project" --seed Missing
  # A lock refresh replaces the generated file, never its symlink target.
  rm "$seed"
  echo unchanged >"$tmp/external"
  ln -s "$tmp/external" "$seed"
  expect pass "replace a stale lockfile" --seed Two
  [ "$(cat "$tmp/external")" = unchanged ] || failed=1
  expect pass "both packages for the second app" --resolved Two "$tmp/xcode.resolved"
  expect fail "other app's packages" --resolved One "$tmp/xcode.resolved"
  printf '{"pins":[%s]}\n' "$other" >"$tmp/xcode.resolved"
  expect fail "missing one of two packages" --resolved Two "$tmp/xcode.resolved"
  printf '{"pins":[%s,%s]}\n' "$pin" "${pin/.git/}" >"$tmp/xcode.resolved"
  expect fail "duplicate normalized URL" --resolved One "$tmp/xcode.resolved"
  rm "$tmp/App/Two/project.yml"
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

APP=""
RESOLVED=""
case "${1:-}" in
  "") ;;
  --self-test)
    self_test
    exit 0
    ;;
  --seed)
    APP="${2:?missing app name}"
    ;;
  --resolved)
    APP="${2:?missing app name}"
    RESOLVED="${3:?missing path to Package.resolved}"
    ;;
  *)
    echo "usage: check-package-pins.sh [--seed APP | --resolved APP FILE | --self-test]" >&2
    exit 2
    ;;
esac

python3 -I - "$APP" "$REPO_ROOT" "$RESOLVED" <<'PY'
import glob
import json
import os
import re
import sys
import tempfile
from pathlib import Path

app, root, resolved_path = sys.argv[1:4]
LOCK_DIR = "tools/swift-pins"
errors = []


def key(url):
    """One spelling per repository: Xcode and SwiftPM differ on case and `.git`."""
    url = url.strip().lower().rstrip("/")
    return url[:-4] if url.endswith(".git") else url


def read_pins(path):
    pins = {}
    identities = set()
    with open(path, encoding="utf-8") as handle:
        for pin in json.load(handle)["pins"]:
            url = key(pin["location"])
            identity = pin["identity"]
            if identity != url.rsplit("/", 1)[-1] or pin["kind"] != "remoteSourceControl":
                errors.append(f"{path}: unexpected identity or source kind for {url}")
            if url in pins or identity in identities:
                errors.append(f"{path}: duplicate package {identity} at {url}")
            identities.add(identity)
            pins[url] = (pin["state"].get("version"), pin["state"].get("revision"))
    return pins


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

# Static: three statements of the same pins.
specs = {}
expected = {}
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
            location = key(url.group(1))
            if location in specs:
                errors.append(f"{name}: duplicate package {location}")
            specs[location] = (version.group(1), name)
            if name == f"App/{app}/project.yml":
                expected[location] = url.group(1)

with open(os.path.join(root, LOCK_DIR, "Package.swift"), encoding="utf-8") as handle:
    manifest = {}
    for url, version in re.findall(r'\.package\(\s*url:\s*"([^"]+)",\s*exact:\s*"([^"]+)"\s*\)', handle.read()):
        if key(url) in manifest:
            errors.append(f"{LOCK_DIR}/Package.swift: duplicate package {url}")
        manifest[key(url)] = version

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
if app:
    if not expected:
        errors.append(f"no remote packages declared for {app}")
        fail()
    if not resolved_path:
        # Each generated project has its own dependency graph. The v2 lock
        # format carries the same revisions without the aggregate manifest's
        # v3 originHash, which belongs to neither app.
        project = Path(root).resolve() / "App" / app / f"{app}.xcodeproj"
        target = project / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        if not project.is_dir() or target.parent.resolve() != target.parent:
            sys.exit(f"error: missing or redirected generated project for {app}")
        pins = [
            {
                "identity": url.rsplit("/", 1)[-1],
                "kind": "remoteSourceControl",
                "location": location,
                "state": {"version": lock[url][0], "revision": lock[url][1]},
            }
            for url, location in sorted(expected.items())
        ]
        target.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as handle:
            json.dump({"version": 2, "pins": pins}, handle, indent=2)
            handle.write("\n")
        os.replace(handle.name, target)
        sys.exit(0)
    if not os.path.isfile(resolved_path):
        errors.append(f"no Package.resolved at {resolved_path}")
        fail()
    got = read_pins(resolved_path)
    for url in sorted(expected.keys() - got.keys()):
        errors.append(f"{app}: missing package {url}")
    for url, (version, revision) in sorted(got.items()):
        if url not in expected:
            errors.append(f"{app}: unexpected package {url}")
        elif (version, revision) != lock[url]:
            errors.append(f"{url} resolved to {version} at {revision}, expected {lock[url]}")
        else:
            print(f"resolved: {url} {version} {revision} (as locked)")
    if errors:
        fail()
    sys.exit(0)

print(f"package pins: {len(lock)} remote packages locked to a commit in {LOCK_DIR}/Package.resolved, as project.yml pins them")
PY
