#!/bin/bash
# Offline fixtures. No signing identities, Apple services or real downloads.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/blurt-transfer.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
transfer="$root/scripts/release-handoff.sh"
reject() {
  if "$@" >log 2>&1; then
    echo "expected rejection: $*" >&2
    exit 1
  fi
}

mkdir -p source/{Blurt.xcarchive,DerivedData,Blurt.app.dSYM,Blurt.app/Versions/B}
echo app >source/Blurt.app/Versions/B/binary
ln -s B source/Blurt.app/Versions/Current
touch source/{Package.resolved,Blurt.entitlements,build-info.txt,sign_update}
chmod +x source/sign_update
mac="$("$transfer" pack mac source mac.tar)"
"$transfer" unpack mac restored mac.tar "$mac"
[ -x restored/sign_update ]
[ -L restored/Blurt.app/Versions/Current ]
[ "$(cat restored/Blurt.app/Versions/Current/binary)" = app ]
[ ! -e restored/DerivedData ]
[ ! -e restored/Blurt.xcarchive ]
reject "$transfer" unpack mac restored mac.tar "$mac"
reject "$transfer" unpack ios wrong-platform mac.tar "$mac"

echo keyboard >source/Blurt.xcarchive/product
ios="$("$transfer" pack ios source ios.tar)"
"$transfer" unpack ios upload ios.tar "$ios"
cmp source/Blurt.xcarchive/product upload/Blurt.xcarchive/product
[ ! -e upload/DerivedData ]
reject "$transfer" unpack ios changed ios.tar "$mac"
reject "$transfer" unpack ios changed ios.tar ""
echo changed >>ios.tar
reject "$transfer" unpack ios changed ios.tar "$ios"
[ ! -e changed ]

ln -s ../DerivedData source/Blurt.xcarchive/link
bad="$("$transfer" pack ios source bad.tar)"
reject "$transfer" unpack ios unsafe bad.tar "$bad"
grep -q 'unsafe link' log

# A failed digest check must stop before extraction or a PATH update.
mkdir bin
cat >bin/curl <<'SH'
#!/bin/bash
echo incorrect >xcodegen.zip
SH
cat >bin/unzip <<'SH'
#!/bin/bash
touch "$RUNNER_TEMP/extracted"
SH
chmod +x bin/*
export RUNNER_TEMP="$tmp" GITHUB_PATH="$tmp/path" PATH="$tmp/bin:$PATH"
reject "$root/scripts/ci-xcodegen.sh"
grep -q 'FAILED' log
[ ! -e extracted ]
[ ! -e path ]
echo "release handoff and XcodeGen checksum checks passed"
