#!/bin/sh
# Generates the Xcode project from project.yml. Run after cloning and whenever
# files are added, removed or moved.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "XcodeGen is missing. Install it with: brew install xcodegen" >&2
  exit 1
fi

cd "$root"
xcodegen generate --quiet
echo "Generated $root/Zen.xcodeproj"
