#!/bin/bash
# Shared by scripts/ios-*.sh: the one simulator signing recipe, and picking a
# simulator. Sourced, not run. Needs python3 (the CLT stub on a bare Mac).
#
# Ad hoc signing (identity "-") is what the simulator accepts without a team,
# and unlike CODE_SIGNING_ALLOWED=NO it embeds the entitlements, so the App
# Group the app and keyboard share works in the simulator too.
# shellcheck disable=SC2034 # used by the scripts that source this file
IOS_SIM_SIGNING=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=)

# ios_generate_project seeds the reviewed revisions before the first build.
# Keep Xcode on those revisions for every scheme, including device archives.
IOS_PROJECT_ARGS=(-disableAutomaticPackageResolution -project "$REPO_ROOT/App/BlurtiOS/BlurtiOS.xcodeproj")

# Where the tests are built for: any simulator, Apple silicon's architecture
# only. Not the simulator they run on, so the build never waits on it:
# xcodebuild resolving a named device stalls while that device boots, and on
# CI a fresh simulator's first boot (its data migration, 2–4 minutes) is what
# the build was meant to overlap. ARCHS=arm64 because a generic destination
# otherwise builds every simulator architecture. The run (test-without-
# building) names the device. ios-check.sh's probe build uses the same, so it
# reuses this build rather than redoing it.
# shellcheck disable=SC2034 # used by the scripts that source this file
IOS_SIM_BUILD=(-destination "generic/platform=iOS Simulator" ARCHS=arm64)

# The iPhone build's derived data, shared so each script's build reuses the
# last one's (ios-check.sh's probe build relies on it). Needs REPO_ROOT set by
# the sourcing script; BLURT_DERIVED_DATA moves it (CI puts it in RUNNER_TEMP).
# shellcheck disable=SC2034 # used by the scripts that source this file
IOS_DERIVED="${BLURT_DERIVED_DATA:-$REPO_ROOT/.build/ios-sim}"

# ios_generate_project → generates App/BlurtiOS/BlurtiOS.xcodeproj from its
# project.yml (none of it is committed), as release-lib.sh's
# generate_mac_project does the Mac's. A subshell: the caller's directory stays.
ios_generate_project() {
  (cd "$REPO_ROOT/App/BlurtiOS" && xcodegen generate --quiet)
  "$REPO_ROOT/scripts/check-package-pins.sh" --seed BlurtiOS
}

# ios_build_install UDID DERIVED → builds BlurtiOS for simulator UDID into
# DERIVED and installs it there. `xcodebuild test` does not reinstall a host app
# it thinks it has installed, and the keyboard is inside it, so a probe run puts
# the last build on the simulator first.
ios_build_install() {
  xcodebuild build "${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOS \
    -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$2" "${IOS_SIM_SIGNING[@]}" -quiet
  xcrun simctl install "$1" "$2/Build/Products/Debug-iphonesimulator/BlurtiOS.app"
}

# ios_resolve_packages DERIVED → resolves the iPhone project's packages into
# DERIVED/SourcePackages before the build, retrying. KeyboardKit and LicenseKit
# arrive as two git clones and two zips from GitHub releases; a transient fetch
# failure would otherwise read as a red build with no test run behind it. What
# resolved is then held to the lockfile (check-package-pins.sh): a tag that
# moved since the pin was reviewed fails here, before anything is built with it.
ios_resolve_packages() {
  local derived="$1" attempt
  for attempt in 1 2 3; do
    if xcodebuild -resolvePackageDependencies "${IOS_PROJECT_ARGS[@]}" \
      -scheme BlurtiOS -derivedDataPath "$derived" -quiet; then
      verify_ios_package_pins
      return
    fi
    echo "ios: package resolution failed (attempt $attempt of 3)" >&2
    [ "$attempt" -lt 3 ] && sleep 20
  done
  return 1
}

verify_ios_package_pins() {
  "$REPO_ROOT/scripts/check-package-pins.sh" --resolved BlurtiOS \
    "$REPO_ROOT/App/BlurtiOS/BlurtiOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
}

# ios_export_attachments RESULT DIR → exports the result bundle RESULT's
# attachments into DIR/attachments and copies each to DIR under the name it was
# attached with: XCTest suggests "blurt-keyboard_0_<uuid>.png" (the name, a
# counter, an id), which lands as DIR/blurt-keyboard.png. A bundle with no
# attachments copies nothing.
ios_export_attachments() {
  xcrun xcresulttool export attachments --path "$1" --output-path "$2/attachments" >/dev/null
  python3 - "$2" <<'PY'
import json, os, shutil, sys
d = sys.argv[1]
try:
    manifest = json.load(open(os.path.join(d, "attachments", "manifest.json")))
except FileNotFoundError:
    sys.exit(0)
for test in manifest:
    for a in test.get("attachments", []):
        human = a["suggestedHumanReadableName"]
        name = human.split("_")[0] + os.path.splitext(human)[1]
        shutil.copy(os.path.join(d, "attachments", a["exportedFileName"]), os.path.join(d, name))
PY
}

# ios_pick_device NAME → prints "udid<TAB>name" for the available simulator
# called NAME on the newest iOS runtime — an iPad too, when it is named — else
# for whichever iPhone this Mac (or CI runner) has; prints nothing if there is
# none. BLURT_SIM_RUNTIME ("18.6", or "18" for any 18.x) keeps the pick to
# simulators on that runtime — the iOS 18 leg of the keyboard flows, where the
# keyboard draws its classic profile.
ios_pick_device() {
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
wanted, runtime = sys.argv[1], sys.argv[2]
runtimes = json.load(sys.stdin)["devices"]
def version(rt):
    m = re.search(r"iOS-(\d+)-(\d+)", rt)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
def on_runtime(rt):
    if not runtime:
        return True
    return ".".join(str(n) for n in version(rt)).startswith(runtime) or str(version(rt)[0]) == runtime
found = []
for rt, devs in runtimes.items():
    if "iOS" not in rt or not on_runtime(rt):
        continue
    for d in devs:
        if d["name"].startswith("iPhone") or d["name"] == wanted:
            found.append((version(rt), d["name"] == wanted, d["name"], d["udid"]))
if not found:
    sys.exit(0)
found.sort(key=lambda f: (f[1], f[0]))
best = found[-1]
print(best[3] + "\t" + best[2])
' "$1" "${BLURT_SIM_RUNTIME:-}"
}

# The simulator every script picks unless BLURT_SIM_DEVICE names another.
IOS_DEFAULT_DEVICE="iPhone 18 Pro"

# ios_require_device SCRIPT → sets UDID and NAME to the simulator to use
# (BLURT_SIM_DEVICE, else IOS_DEFAULT_DEVICE, else any iPhone), or exits
# with an error naming SCRIPT when this Mac has none.
ios_require_device() {
  local picked
  picked="$(ios_pick_device "${BLURT_SIM_DEVICE:-$IOS_DEFAULT_DEVICE}")"
  if [ -z "$picked" ]; then
    echo "$1: no iPhone simulator available (xcrun simctl list devices${BLURT_SIM_RUNTIME:+; BLURT_SIM_RUNTIME=$BLURT_SIM_RUNTIME})" >&2
    exit 1
  fi
  # shellcheck disable=SC2034 # used by the scripts that source this file
  UDID="${picked%%	*}"
  # shellcheck disable=SC2034 # used by the scripts that source this file
  NAME="${picked#*	}"
  # BLURT_SIM_FRESH=1 (check.yml's iPhone jobs) runs on a new simulator of the
  # picked one's type and runtime rather than the runner image's own: every
  # first boot migrates data, but the image's device took 138–250 s to boot and
  # launch an app in a probe, a fresh one 148–158 s. Off by default, so a Mac
  # doesn't collect a simulator per run.
  if [ "${BLURT_SIM_FRESH:-0}" = "1" ]; then
    UDID="$(ios_fresh_device "$UDID" "$NAME")"
    NAME="$NAME (fresh)"
  fi
}

# ios_fresh_device UDID NAME → creates a simulator of UDID's device type and
# runtime, named "NAME (fresh)", and prints its udid.
ios_fresh_device() {
  local kind
  kind="$(xcrun simctl list devices -j | python3 -c '
import json, sys
for devs in json.load(sys.stdin)["devices"].values():
    for d in devs:
        if d["udid"] == sys.argv[1]:
            print(d["deviceTypeIdentifier"])
            sys.exit(0)
sys.exit("ios_fresh_device: no simulator " + sys.argv[1])
' "$1")"
  xcrun simctl create "$2 (fresh)" "$kind" "$(ios_device_runtime_id "$1")"
}

# ios_boot_async UDID → starts booting the simulator and returns at once, so
# the boot runs under the build that follows; ios_wait_booted then waits for
# whatever is left of it. A fresh CI simulator spends 2–11 minutes in its
# first boot (data migration), which used to come before the build rather
# than beside it.
ios_boot_async() {
  xcrun simctl boot "$1" >/dev/null 2>&1 &
}

# ios_wait_booted UDID → boots the simulator if needed and waits for it.
ios_wait_booted() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null
}

# ios_device_scale UDID → prints the simulator's screen scale (2 or 3): the
# pixels per point a screenshot of it has, read from its device type's
# profile (the iPhone SE is 2×, every Face ID phone 3×).
ios_device_scale() {
  xcrun simctl list devices -j | python3 -c '
import json, subprocess, sys
udid = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
kind = next((d["deviceTypeIdentifier"] for devs in devices.values() for d in devs if d["udid"] == udid), None)
if kind is None:
    sys.exit(f"ios_device_scale: no simulator {udid}")
types = json.loads(subprocess.run(["xcrun", "simctl", "list", "devicetypes", "-j"], capture_output=True, text=True,
                                  check=True).stdout)["devicetypes"]
bundle = next(t["bundlePath"] for t in types if t["identifier"] == kind)
scale = subprocess.run(["plutil", "-extract", "capabilities.ArtworkTraits.ArtworkDeviceScaleFactor", "raw",
                        bundle + "/Contents/Resources/capabilities.plist"], capture_output=True, text=True,
                       check=True).stdout.strip()
print(int(float(scale)))
' "$1"
}

# ios_device_runtime_id UDID → prints the simulator's runtime identifier
# (com.apple.CoreSimulator.SimRuntime.iOS-27-0).
ios_device_runtime_id() {
  xcrun simctl list devices -j | python3 -c '
import json, sys
udid = sys.argv[1]
for rt, devs in json.load(sys.stdin)["devices"].items():
    if any(d["udid"] == udid for d in devs):
        print(rt)
        break
' "$1"
}

# ios_device_runtime UDID → prints the iOS version the simulator runs ("27.0").
ios_device_runtime() {
  ios_device_runtime_id "$1" | python3 -c '
import re, sys
rt = sys.stdin.read().strip()
m = re.search(r"iOS-(\d+)-(\d+)", rt)
print(f"{m.group(1)}.{m.group(2)}" if m else rt)
'
}
