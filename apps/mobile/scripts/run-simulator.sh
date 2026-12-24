#!/bin/sh
# Builds the app for the iOS Simulator and installs it on a booted (or named) simulator.
#
#   scripts/run-simulator.sh                 # first booted simulator, else the first iPhone
#   scripts/run-simulator.sh <simulator-udid>
#
# The app is installed, not launched: open it from the simulator's home screen.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
"$root/scripts/bootstrap.sh"

udid="${1:-}"
if [ -z "$udid" ]; then
  udid="$(xcrun simctl list devices booted | sed -n 's/.*(\([0-9A-F-]\{36\}\)) (Booted).*/\1/p' | head -n 1)"
fi
if [ -z "$udid" ]; then
  udid="$(xcrun simctl list devices available | sed -n 's/.*iPhone.*(\([0-9A-F-]\{36\}\)).*/\1/p' | head -n 1)"
fi
if [ -z "$udid" ]; then
  echo "No iPhone simulator found. Add one in Xcode > Settings > Components." >&2
  exit 1
fi

derived="$root/build/DerivedData"
xcodebuild \
  -project "$root/Zen.xcodeproj" \
  -scheme Zen \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath "$derived" \
  build

xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl install "$udid" "$derived/Build/Products/Debug-iphonesimulator/Zen.app"
echo "Installed Zen on simulator $udid"
