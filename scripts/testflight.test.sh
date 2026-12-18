#!/usr/bin/env bash
# Exercise the actual bump and push decision in a disposable checkout. Never
# contact a remote, sign with an Apple identity or submit a build.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-testflight-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
spec=App/BlurtiOS/project.yml
mkdir -p "$tmp/scripts" "$tmp/App/BlurtiOS"
cp "$root"/scripts/{testflight,ios-lib,release-lib}.sh "$tmp/scripts/"
cd "$tmp"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q
git config user.name "TestFlight test"
git config user.email "test@example.invalid"
git config commit.gpgsign false
git config core.hooksPath /dev/null

reject() {
  if scripts/testflight.sh "$@" >/dev/null 2>&1; then
    echo "unexpected success: $*" >&2
    exit 1
  fi
}

target() {
  printf '  %s:\n    CFBundleShortVersionString: "0.1.1"\n    CFBundleVersion: "%s"\n' "$1" "$2"
}
{
  target BlurtiOS 8
  target BlurtKeyboard 8
} >"$spec"
git add .
git commit -qm base
base="$(git rev-parse HEAD)"
result="$(scripts/testflight.sh resolve "$base")"
[ -z "$result" ]
reject resolve 0000000000000000000000000000000000000000
for bad in 7 8 09 10000 '9/foo' '9.1' '9;echo injected'; do
  reject bump "$bad"
done

[ "$(scripts/testflight.sh bump)" = 9 ]
[ "$(git diff --name-only "$base")" = "$spec" ]
[ "$(git diff --numstat "$base" | cut -f1,2)" = $'2\t2' ]
[ "$(scripts/testflight.sh resolve "$base")" = $'build=9\nversion=0.1.1' ]
[ "$(scripts/testflight.sh bump 13)" = 13 ]
[ "$(scripts/testflight.sh resolve "$base")" = $'build=13\nversion=0.1.1' ]

echo '# ordinary project edit' >>"$spec"
result="$(scripts/testflight.sh resolve "$(git rev-parse HEAD)")"
[ -z "$result" ]
reject bump 14
git restore "$spec"
sed -i.bak '1,3s/0\.1\.1/0.1.2/' "$spec"
reject resolve "$base"
rm "$spec.bak"
target BlurtiOS 7 >"$spec"
reject resolve "$base"
target BlurtKeyboard 8 >>"$spec"
reject resolve "$base"
target BlurtiOS 7 >"$spec"
target BlurtKeyboard 7 >>"$spec"
reject resolve "$base"
echo "TestFlight bump and merge checks passed"
