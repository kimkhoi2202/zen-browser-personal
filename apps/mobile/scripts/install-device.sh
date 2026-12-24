#!/bin/sh
# Builds a release copy signed for development and installs it on an iPhone connected by cable.
# For use before TestFlight is available. The app keeps working until the team's development
# profile expires.
#
#   ZEN_TEAM_ID=XXXXXXXXXX scripts/install-device.sh            # the first connected iPhone
#   ZEN_TEAM_ID=XXXXXXXXXX scripts/install-device.sh <udid>     # a particular one
#   ZEN_TEAM_ID=XXXXXXXXXX scripts/install-device.sh --build-only
#
# The iPhone must be unlocked, trust this Mac, have Developer Mode on, and be one of the
# devices registered to the team.
#
# Every install also hands over the sites you're signed in to in Zen on this Mac, so the phone
# opens already signed in (see scripts/transfer-cookies.py; over the cable only, never a server).
# The cookies are never built into the app. To install without them:
#
#   ZEN_SIGN_INS=0 ZEN_TEAM_ID=XXXXXXXXXX scripts/install-device.sh
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
team="${ZEN_TEAM_ID:-}"
if [ -z "$team" ]; then
  echo "Set ZEN_TEAM_ID to your Apple Developer team ID." >&2
  exit 1
fi

"$root/scripts/bootstrap.sh"

derived="$root/build/DerivedData-device"
xcodebuild \
  -project "$root/Zen.xcodeproj" \
  -scheme Zen \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$derived" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" \
  CURRENT_PROJECT_VERSION="$(date +%Y%m%d%H%M)" \
  build | grep -E "error|warning: |BUILD (SUCCEEDED|FAILED)" || true

app="$derived/Build/Products/Release-iphoneos/Zen.app"
[ -d "$app" ] || { echo "The build did not produce $app." >&2; exit 1; }
[ "${1:-}" = "--build-only" ] && { echo "Built $app. Nothing was installed."; exit 0; }

device="${1:-}"
if [ -z "$device" ]; then
  list="$(mktemp)"
  xcrun devicectl list devices --json-output "$list" >/dev/null
  device="$(/usr/bin/python3 -c '
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
for d in devices:
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if hw.get("reality") == "physical" and hw.get("deviceType") == "iPhone" and (conn.get("tunnelState") == "connected" or conn.get("transportType") == "wired"):
        print(hw.get("udid")); break
' "$list")"
  rm -f "$list"
fi
if [ -z "$device" ]; then
  echo "No iPhone is connected. Plug it in, unlock it and trust this Mac, then run this again." >&2
  exit 1
fi

xcrun devicectl device install app --device "$device" "$app"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
if [ "${ZEN_SIGN_INS:-1}" != "0" ]; then
  # Copied in before launch, so the app signs in to everything as it opens.
  "$root/scripts/transfer-cookies.py" --device "$device" --bundle-id "$bundle_id" \
    || echo "The app is installed, but your sign-ins weren't handed over. Run scripts/transfer-cookies.py --device $device to try again." >&2
fi
xcrun devicectl device process launch --device "$device" "$bundle_id" >/dev/null || true
echo "Installed on $device."
