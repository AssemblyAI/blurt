#!/bin/bash
# Independent checks on the signing machine, before importing any keys.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"

dir="${1:?expected unsigned build directory}"
channel="${2:?expected release or staging}"
spec="$REPO_ROOT/App/Blurt/project.yml"
version="$(require_project_version "$spec")"
build="$(parse_bundle_version <"$spec")"
key="$(parse_sparkle_public_key <"$spec")"
feed="$(sparkle_feed_url "$channel")"
sha="$(git -C "$REPO_ROOT" rev-parse HEAD)"

[ "$(parse_build_info_git_sha <"$dir/build-info.txt")" = "$sha" ] || die "unsigned app built from another commit"
[ "$(parse_build_info_channel <"$dir/build-info.txt")" = "$channel" ] || die "wrong unsigned build channel"
[ -d "$dir/Blurt.app.dSYM" ] || die "missing release symbols"
"$REPO_ROOT/scripts/check-package-pins.sh" --resolved Blurt "$dir/Package.resolved"
verify_sparkle_signer "$dir/sign_update"

# XcodeGen produces the entitlement file on a different machine. Only
# authorize the capabilities reviewed here, including on local releases.
python3 -I - "$dir" "$version" "$build" "$key" "$feed" <<'PY'
import pathlib, plistlib, sys
root = pathlib.Path(sys.argv[1])
info = plistlib.loads((root / "Blurt.app/Contents/Info.plist").read_bytes())
expected = {
    "CFBundleIdentifier": "dev.alex.blurt",
    "CFBundleExecutable": "Blurt",
    "CFBundleShortVersionString": sys.argv[2],
    "CFBundleVersion": sys.argv[3],
    "SUPublicEDKey": sys.argv[4],
    "SUFeedURL": sys.argv[5],
}
for name, value in expected.items():
    if not value or info.get(name) != value:
        sys.exit(f"error: unexpected {name} in unsigned app")
permissions = plistlib.loads((root / "Blurt.entitlements").read_bytes())
allowed = {
    "com.apple.security.app-sandbox": False,
    "com.apple.security.automation.apple-events": True,
    "com.apple.security.device.audio-input": True,
    "com.apple.security.network.client": True,
}
if permissions != allowed or not all(type(x) is bool for x in permissions.values()):
    sys.exit("error: unexpected release entitlements")
PY
info "verified unsigned Blurt $version ($build) for $channel at $sha"
