#!/bin/sh
# Builds for the simulator and prints only errors, warnings and the result.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
"$root/scripts/bootstrap.sh" >/dev/null
# A simulator's ID as the first argument builds for that one; otherwise any simulator.
udid="${1:-}"
if [ -n "$udid" ]; then destination="platform=iOS Simulator,id=$udid"; else destination="generic/platform=iOS Simulator"; fi
xcodebuild -project "$root/Zen.xcodeproj" -scheme Zen -configuration Debug \
  -destination "$destination" -derivedDataPath "$root/build/DerivedData" build 2>&1 \
  | sed 's/\x1b\[[0-9;]*m//g' | grep -E "^/.*(error|warning): |BUILD (SUCCEEDED|FAILED)" | sort -u
