#!/bin/bash
# Shared by scripts/ios-*.sh: the one simulator signing recipe, and picking a
# simulator. Sourced, not run. Needs python3 (the CLT stub on a bare Mac).
#
# Ad hoc signing (identity "-") is what the simulator accepts without a team,
# and unlike CODE_SIGNING_ALLOWED=NO it embeds the entitlements, so the App
# Group the app and keyboard share works in the simulator too.
# shellcheck disable=SC2034 # used by the scripts that source this file
IOS_SIM_SIGNING=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=)

# BlurtiOS carries only the local BlurtEngine package (no remote SPM dependencies).
IOS_PROJECT_ARGS=(-project "$REPO_ROOT/App/BlurtiOS/BlurtiOS.xcodeproj")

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

# ios_run_probe UDID DERIVED RESULTS [EXTRA_ARGS...] → runs BlurtiOSProbe UI
# tests against simulator UDID with the shared signing and diagnostics flags.
ios_run_probe() {
  local udid="$1" derived="$2" results="$3"
  shift 3
  xcodebuild test "${IOS_PROJECT_ARGS[@]}" -scheme BlurtiOSProbe \
    -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$derived" \
    -resultBundlePath "$results" "${IOS_SIM_SIGNING[@]}" -collect-test-diagnostics never "$@"
}

# ios_keyboard_sheet DIR PREFIX STRIP_ERE COLUMNS → crops the bottom 45% (the
# keyboard) of every DIR/PREFIX*.png (excluding *-crop.png) and composites them
# into DIR/sheet.png via design-diff.swift sheet. Returns 0 silently if no PNGs
# match.
ios_keyboard_sheet() {
  local dir="$1" prefix="$2" strip_ere="$3" columns="$4"
  local captions=() shot crop h w ch step label
  for shot in "$dir"/"$prefix"*.png; do
    [ -e "$shot" ] || continue
    case "$shot" in *-crop.png) continue ;; esac
    crop="${shot%.png}-crop.png"
    h="$(sips -g pixelHeight "$shot" | awk '/pixelHeight/ {print $2}')" || return 1
    w="$(sips -g pixelWidth "$shot" | awk '/pixelWidth/ {print $2}')" || return 1
    [ -n "$h" ] && [ -n "$w" ] || return 1
    ch=$((h * 45 / 100))
    # sips wants the offset plus the height strictly inside the image.
    sips -c "$ch" "$w" --cropOffset $((h - ch - 1)) 0 "$shot" --out "$crop" >/dev/null || return 1
    step="$(basename "$shot" .png)"
    label="$(printf '%s\n' "$step" | sed -E "s/^${strip_ere}//")"
    captions+=("${label}=$crop")
  done
  if [ "${#captions[@]}" -gt 0 ]; then
    swift "$REPO_ROOT/scripts/design-diff.swift" sheet --out "$dir/sheet.png" --columns "$columns" --scale 0.5 \
      "${captions[@]}" >/dev/null || return 1
  fi
}

# ios_xccov_files RESULTS PREFIX → prints "rel<TAB>covered<TAB>executable" for
# every source file under REPO_ROOT/PREFIX in RESULTS. Static-framework files
# linked into both app and keyboard binaries are deduplicated by keeping the
# higher covered-line count.
ios_xccov_files() {
  local results="$1" prefix="$2"
  xcrun xccov view --report --json "$results" | python3 -c '
import json, sys
root, prefix = sys.argv[1] + "/", sys.argv[2]
best = {}
for target in json.load(sys.stdin)["targets"]:
    for f in target["files"]:
        path = f["path"]
        rel = path[len(root):] if path.startswith(root) else path
        if not rel.startswith(prefix):
            continue
        if f["coveredLines"] >= best.get(rel, (0, 0))[0]:
            best[rel] = (f["coveredLines"], f["executableLines"])
for rel, (covered, total) in sorted(best.items()):
    print(f"{rel}\t{covered}\t{total}")
' "$REPO_ROOT" "$prefix"
}

# ios_resolve_packages DERIVED → resolves the local BlurtEngine package into DERIVED.
ios_resolve_packages() {
  local derived="$1"
  xcodebuild -resolvePackageDependencies "${IOS_PROJECT_ARGS[@]}" \
    -scheme BlurtiOS -derivedDataPath "$derived" -quiet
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
  local json err
  err="$(mktemp)"
  if ! json="$(xcrun simctl list devices available -j 2>"$err")"; then
    echo "ios_pick_device: xcrun simctl failed (CoreSimulatorService unavailable? If running in a sandbox, retry unsandboxed):" >&2
    head -n 5 "$err" | sed 's/^/  /' >&2
    rm -f "$err"
    return 1
  fi
  rm -f "$err"
  python3 -c '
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
' "$1" "${BLURT_SIM_RUNTIME:-}" <<<"$json"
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

# _ios_device_info UDID CALLER → prints "deviceTypeIdentifier<TAB>runtimeId"
# for simulator UDID in one simctl call.
_ios_device_info() {
  xcrun simctl list devices -j | python3 -c '
import json, sys
udid, caller = sys.argv[1], sys.argv[2]
for rt, devs in json.load(sys.stdin)["devices"].items():
    for d in devs:
        if d["udid"] == udid:
            print(d["deviceTypeIdentifier"] + "\t" + rt)
            sys.exit(0)
sys.exit(f"{caller}: no simulator {udid}")
' "$1" "$2"
}

# ios_fresh_device UDID NAME → creates a simulator of UDID's device type and
# runtime, named "NAME (fresh)", and prints its udid.
ios_fresh_device() {
  local info kind rt
  info="$(_ios_device_info "$1" ios_fresh_device)"
  kind="${info%%	*}"
  rt="${info#*	}"
  xcrun simctl create "$2 (fresh)" "$kind" "$rt"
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

# ios_show_software_keyboard UDID → keep the simulator's on-screen keyboard
# visible even when Device Hub / Simulator sees a hardware keyboard attached.
# Uses `com.apple.keyboard.preferences` (not `com.apple.Preferences`).
ios_show_software_keyboard() {
  xcrun simctl spawn "$1" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool NO 2>/dev/null || true
  xcrun simctl spawn "$1" defaults write com.apple.keyboard.preferences HardwareKeyboardLastSeen -bool NO 2>/dev/null || true
}

# ios_device_scale UDID → prints the simulator's screen scale (2 or 3): the
# pixels per point a screenshot of it has, read from its device type's
# profile (the iPhone SE is 2×, every Face ID phone 3×).
ios_device_scale() {
  local info kind
  info="$(_ios_device_info "$1" ios_device_scale)"
  kind="${info%%	*}"
  python3 -c '
import json, subprocess, sys
kind = sys.argv[1]
types = json.loads(subprocess.run(["xcrun", "simctl", "list", "devicetypes", "-j"], capture_output=True, text=True,
                                  check=True).stdout)["devicetypes"]
bundle = next(t["bundlePath"] for t in types if t["identifier"] == kind)
scale = subprocess.run(["plutil", "-extract", "capabilities.ArtworkTraits.ArtworkDeviceScaleFactor", "raw",
                        bundle + "/Contents/Resources/capabilities.plist"], capture_output=True, text=True,
                       check=True).stdout.strip()
print(int(float(scale)))
' "$kind"
}

# ios_device_runtime_id UDID → prints the simulator's runtime identifier
# (com.apple.CoreSimulator.SimRuntime.iOS-27-0).
ios_device_runtime_id() {
  local info
  info="$(_ios_device_info "$1" ios_device_runtime_id)"
  printf '%s\n' "${info#*	}"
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
