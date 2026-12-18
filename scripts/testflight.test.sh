#!/usr/bin/env bash
# Exercise the actual bump and push decision in a disposable checkout. Never
# contact a remote, sign with an Apple identity or submit a build.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-testflight-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
spec=App/BlurtiOS/project.yml
mkdir -p "$tmp/scripts" "$tmp/App/BlurtiOS"
cp "$root"/scripts/{testflight,ios-lib,release-lib,check-release-notes}.sh "$tmp/scripts/"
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

write_notes() {
  printf '<!-- context only -->\n\n- Improve keyboard suggestions\n' >"release-notes/ios/$1.md"
  git commit -qm "Write notes" -- "release-notes/ios/$1.md"
}

[ "$(scripts/testflight.sh bump)" = 9 ]
[ "$(git diff --name-only "$base")" = "$spec"$'\nrelease-notes/ios/9.md' ]
[ "$(git diff --numstat "$base" -- "$spec" | cut -f1,2)" = $'2\t2' ]
reject resolve "$base"
if scripts/check-release-notes.sh >/dev/null; then
  echo "untouched TestFlight notes passed lint" >&2
  exit 1
fi
write_notes 9
scripts/check-release-notes.sh
[ "$(scripts/testflight.sh resolve "$base")" = $'build=9\nversion=0.1.1' ]
git tag ios-v0.1.1-build.9
echo change >App/BlurtiOS/app
git add App/BlurtiOS/app
git commit -qm "Improve keyboard suggestions"
git tag v1.0.0
[ "$(scripts/testflight.sh bump 13)" = 13 ]
grep -q 'Commits since ios-v0.1.1-build.9' release-notes/ios/13.md
grep -q 'Improve keyboard suggestions' release-notes/ios/13.md
write_notes 13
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
git restore "$spec"

# Stub the entire GitHub boundary. A retry sees the existing tag and reads
# the prerelease without a second create. Keep captures out of the worktree.
mkdir -p "$tmp/.git/bin"
cat >"$tmp/.git/bin/gh" <<'SH'
#!/bin/bash
set -eu
echo "$*" >>.git/calls
case "$2" in
  create) cat >.git/body ;;
  view) ;;
  *) exit 1 ;;
esac
echo "https://example.invalid/releases/tag/$3"
SH
chmod +x "$tmp/.git/bin/gh"
export PATH="$tmp/.git/bin:$PATH" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_STEP_SUMMARY="$tmp/.git/summary"
GITHUB_SHA="$(git rev-parse HEAD)"
export GITHUB_SHA
GITHUB_REF=refs/heads/other reject prerelease
GITHUB_SHA="$base" reject prerelease
[ ! -f .git/calls ]
scripts/testflight.sh prerelease
tag=ios-v0.1.1-build.13
grep -Fx "release create $tag --target $GITHUB_SHA --prerelease --latest=false --title Blurt for iOS 0.1.1 (TestFlight build 13) --notes-file -" .git/calls
grep -Fx -- '- Improve keyboard suggestions' .git/body
if grep -q 'context only' .git/body; then exit 1; fi
git tag "$tag"
reject resolve "$base"
scripts/testflight.sh prerelease
grep -q "^release view $tag " .git/calls
git tag -f "$tag" "$base"
reject prerelease
[ "$(grep -c '^release create ' .git/calls)" = 1 ]
echo "TestFlight bump, merge and prerelease checks passed"
