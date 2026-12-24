#!/bin/sh
# Archives a release build for TestFlight and, only when asked, uploads it.
#
#   ZEN_TEAM_ID=XXXXXXXXXX scripts/testflight.sh            # archive and export an .ipa
#   ZEN_TEAM_ID=XXXXXXXXXX scripts/testflight.sh --upload   # archive and send it to App Store Connect
#
# Before the first run:
#   1. Xcode > Settings > Accounts is signed in to the Apple ID that owns the team.
#   2. Config/Local.xcconfig sets ZEN_BUNDLE_ID to a bundle ID of yours, and App Store
#      Connect has an app with that bundle ID.
#
# The team ID is never written to the repository. Each run gets its own build number, the
# time it started, because App Store Connect refuses a number it has seen before.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
team="${ZEN_TEAM_ID:-}"
if [ -z "$team" ]; then
  echo "Set ZEN_TEAM_ID to your Apple Developer team ID (developer.apple.com > Membership)." >&2
  exit 1
fi

destination="export"
case "${1:-}" in
  "") ;;
  --upload) destination="upload" ;;
  *) echo "Unknown option: $1" >&2; exit 1 ;;
esac

"$root/scripts/bootstrap.sh"

build_number="${ZEN_BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
out="$root/build/testflight"
archive="$out/Zen.xcarchive"
rm -rf "$archive" "$out/export"
mkdir -p "$out"

xcodebuild \
  -project "$root/Zen.xcodeproj" \
  -scheme Zen \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$root/build/DerivedData" \
  -archivePath "$archive" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" \
  CURRENT_PROJECT_VERSION="$build_number" \
  archive

cat > "$out/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>$destination</string>
	<key>teamID</key>
	<string>$team</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>testFlightInternalTestingOnly</key>
	<true/>
</dict>
</plist>
PLIST

xcodebuild \
  -exportArchive \
  -archivePath "$archive" \
  -exportPath "$out/export" \
  -exportOptionsPlist "$out/ExportOptions.plist" \
  -allowProvisioningUpdates

if [ "$destination" = "upload" ]; then
  echo "Build $build_number was sent to App Store Connect. It appears under TestFlight once Apple has processed it."
else
  echo "Build $build_number is at $out/export/Zen.ipa. Nothing was uploaded."
fi
