#!/bin/bash
# Builds Specto for a real iPhone or iPad, with the Apple Watch app it carries, and installs it.
# The device must have been paired with this Mac once; after that it is reached over the cable
# or over the local network, whichever is there.
#
#   Scripts/install-device.sh                 # the first paired iPhone or iPad
#   Scripts/install-device.sh "My iPhone"     # by name or by identifier
#   Scripts/install-device.sh --renew         # the same, signed for a fresh seven days
#
# Signing needs your Apple developer team in Config/Local.xcconfig (docs/mobile.md). With a free
# team the app runs until its provisioning profile is seven days old, and Xcode goes on signing
# with that profile for as long as it is valid: an install by itself adds no days. --renew sets
# Xcode's copies of the app's profiles aside first, so that it asks Apple for new ones. Either
# way the app's data is kept.
#
# It installs the Release build. CONFIGURATION=Debug Scripts/install-device.sh installs the slower
# Debug one, with the debug launch arguments and the web views open to Safari's inspector.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIGURATION="${CONFIGURATION:-Release}"

if ! grep -q "^DEVELOPMENT_TEAM" Config/Local.xcconfig 2>/dev/null; then
  echo "Put your Apple developer team in Config/Local.xcconfig first: DEVELOPMENT_TEAM = ABCDE12345" >&2
  exit 1
fi

RENEW=0
WANTED=""
for ARGUMENT in "$@"; do
  case "$ARGUMENT" in
    --renew)
      RENEW=1
      ;;
    -*)
      echo "Unknown option: $ARGUMENT" >&2
      exit 2
      ;;
    *)
      if [ -n "$WANTED" ]; then
        echo "One device at a time: \"$WANTED\" or \"$ARGUMENT\"?" >&2
        exit 2
      fi
      WANTED="$ARGUMENT"
      ;;
  esac
done
LIST="$(mktemp)"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
ASIDE=""

# Puts the profiles set aside for --renew back when the build did not get to its end.
restore_profiles() {
  [ -n "$ASIDE" ] || return 0
  for PROFILE in "$ASIDE"/*.mobileprovision; do
    [ -e "$PROFILE" ] || continue
    mv "$PROFILE" "$PROFILES/"
  done
  rm -rf "$ASIDE"
  ASIDE=""
}

trap 'rm -f "$LIST"; restore_profiles' EXIT
xcrun devicectl list devices --json-output "$LIST" >/dev/null

DEVICE="$(python3 - "$LIST" "$WANTED" <<'PY'
import json
import sys

devices = json.load(open(sys.argv[1]))["result"]["devices"]
wanted = sys.argv[2].lower()
for device in devices:
    hardware = device.get("hardwareProperties", {})
    # A device that was only just plugged in may not say yet that it is a real one.
    if hardware.get("platform") != "iOS" or hardware.get("reality", "physical") != "physical":
        continue
    if device.get("connectionProperties", {}).get("pairingState") != "paired":
        continue
    name = device.get("deviceProperties", {}).get("name", "")
    udid = hardware.get("udid", "")
    if wanted and wanted not in (name.lower(), udid.lower(), device.get("identifier", "").lower()):
        continue
    print(udid)
    break
PY
)"

if [ -z "$DEVICE" ]; then
  echo "No paired iPhone or iPad found${WANTED:+ named \"$WANTED\"}. Connect it by cable once and trust this Mac." >&2
  exit 1
fi

python3 Scripts/generate-mobile-project.py --check

STARTED="$(date +%s)"
if [ "$RENEW" = 1 ] && [ -d "$PROFILES" ]; then
  # The bundle ID as the build resolves it: Config/Local.xcconfig may have its own.
  BUNDLE_ID="$(xcodebuild \
    -project SpectoMobile.xcodeproj \
    -scheme SpectoMobile \
    -configuration "$CONFIGURATION" \
    -showBuildSettings 2>/dev/null |
    awk '$1 == "SPECTO_BUNDLE_ID" && !seen++ { print $3 }')"
  if [ -z "$BUNDLE_ID" ]; then
    echo "Could not read SPECTO_BUNDLE_ID from the build settings, so no profile was set aside." >&2
    exit 1
  fi
  ASIDE="$(mktemp -d)"
  python3 - "$PROFILES" "$ASIDE" "$BUNDLE_ID" <<'PY'
import os
import plistlib
import shutil
import subprocess
import sys

folder, aside, bundle_id = sys.argv[1:4]
for name in os.listdir(folder):
    if not name.endswith(".mobileprovision"):
        continue
    path = os.path.join(folder, name)
    decoded = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True).stdout
    try:
        profile = plistlib.loads(decoded)
    except Exception:
        continue
    entitlements = profile.get("Entitlements", {})
    # Development profiles only: one for the App Store, Ad Hoc or an enterprise is not Xcode's
    # to ask for again, and is left alone.
    if not entitlements.get("get-task-allow") or "ProvisionedDevices" not in profile:
        continue
    # "TEAMID.bundle.id": the app itself, or a part of it such as the Watch app. Profiles of
    # other apps stay where they are.
    app_id = entitlements.get("application-identifier", "").partition(".")[2]
    if app_id == bundle_id or app_id.startswith(bundle_id + "."):
        shutil.move(path, os.path.join(aside, name))
PY
fi

build_for_device() {
  xcodebuild \
    -project SpectoMobile.xcodeproj \
    -scheme SpectoMobile \
    -configuration "$CONFIGURATION" \
    -destination "platform=iOS,id=$DEVICE" \
    -derivedDataPath .build/xcode-mobile-device \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    -quiet \
    build
}

# Whether a provisioning profile lets an app run on a device.
profile_lists_device() {
  python3 - "$1" "$2" <<'PY'
import os
import plistlib
import subprocess
import sys

path, device = sys.argv[1:3]
if not os.path.exists(path):
    sys.exit(1)
decoded = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True).stdout
profile = plistlib.loads(decoded)
sys.exit(0 if profile.get("ProvisionsAllDevices") or device in profile.get("ProvisionedDevices", []) else 1)
PY
}

build_for_device

# The build signed with new profiles, so the ones set aside are of no more use.
if [ -n "$ASIDE" ]; then
  rm -rf "$ASIDE"
  ASIDE=""
fi

APP=".build/xcode-mobile-device/Build/Products/$CONFIGURATION-iphoneos/Specto.app"
WATCH_APP="$APP/Watch/SpectoWatch.app"

# An Apple Watch refuses a Watch app whose profile leaves it out: "This app cannot be installed
# because its integrity could not be verified" (2026-12-12). Xcode registers only the device it
# builds for, which is the iPhone. So when the paired Watch is missing, the Watch app is built for
# the Watch once, which registers it with the team and gets a profile that lists it, and the app
# is signed again with that profile in place of the ones that leave the Watch out.
WATCH="$(python3 - "$LIST" <<'PY'
import json
import sys

for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware = device.get("hardwareProperties", {})
    if hardware.get("platform") != "watchOS" or hardware.get("reality", "physical") != "physical":
        continue
    if device.get("connectionProperties", {}).get("pairingState") != "paired":
        continue
    print(hardware.get("udid", ""))
    break
PY
)"
if [ -n "$WATCH" ] && [ -d "$WATCH_APP" ] && ! profile_lists_device "$WATCH_APP/embedded.mobileprovision" "$WATCH"; then
  echo "The Watch app's profile leaves out your Apple Watch; registering the Watch with your team."
  if xcodebuild \
    -project SpectoMobile.xcodeproj \
    -scheme SpectoWatch \
    -configuration "$CONFIGURATION" \
    -destination "platform=watchOS,id=$WATCH" \
    -derivedDataPath .build/xcode-mobile-device \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    -quiet \
    build; then
    WATCH_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$WATCH_APP/Info.plist")"
    ASIDE="$(mktemp -d)"
    python3 - "$PROFILES" "$ASIDE" "$WATCH_BUNDLE_ID" "$WATCH" <<'PY'
import os
import plistlib
import shutil
import subprocess
import sys

folder, aside, bundle_id, watch = sys.argv[1:5]
for name in os.listdir(folder):
    if not name.endswith(".mobileprovision"):
        continue
    path = os.path.join(folder, name)
    decoded = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True).stdout
    try:
        profile = plistlib.loads(decoded)
    except Exception:
        continue
    entitlements = profile.get("Entitlements", {})
    # Development profiles only, as for --renew.
    if not entitlements.get("get-task-allow") or "ProvisionedDevices" not in profile:
        continue
    app_id = entitlements.get("application-identifier", "").partition(".")[2]
    if app_id == bundle_id and watch not in profile["ProvisionedDevices"]:
        shutil.move(path, os.path.join(aside, name))
PY
    build_for_device
    rm -rf "$ASIDE"
    ASIDE=""
  fi
  if ! profile_lists_device "$WATCH_APP/embedded.mobileprovision" "$WATCH"; then
    echo "The Watch app is still not signed for your Apple Watch, which will refuse it. Wake the Watch, keep it near the iPhone and run this again." >&2
  fi
fi

xcrun devicectl device install app --device "$DEVICE" "$APP"

echo "Installed Specto. The first time, trust the developer on the device:"
echo "Settings > General > VPN & Device Management."

# Until when the device opens this install, and whether --renew got what it asked for.
python3 - "$APP/embedded.mobileprovision" "$RENEW" "$STARTED" <<'PY'
import datetime
import os
import plistlib
import subprocess
import sys

path, renew, started = sys.argv[1], sys.argv[2] == "1", int(sys.argv[3])
if not os.path.exists(path):
    sys.exit(0)
decoded = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True).stdout
profile = plistlib.loads(decoded)
utc = datetime.timezone.utc
created = profile["CreationDate"].replace(tzinfo=utc)
expires = profile["ExpirationDate"].replace(tzinfo=utc).astimezone()
print(f"Signed until {expires:%Y-%m-%d %H:%M}.")
# Apple's clock and this Mac's may differ by a little.
if renew and created.timestamp() < started - 600:
    print(
        f"--renew got no new profile: the one in use was made {created.astimezone():%Y-%m-%d %H:%M}.",
        file=sys.stderr,
    )
    sys.exit(2)
PY
