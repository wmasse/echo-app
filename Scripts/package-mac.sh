#!/bin/bash
# Builds a universal (Apple silicon + Intel) Release of the Mac app and zips it for a GitHub release.
# Output: build/release/Echo-mac.zip
# Keys come from Config/Secrets.xcconfig if present; without it the app builds with those features off.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT=build/release
DERIVED=build/release-derived

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }
[ -f Config/Secrets.xcconfig ] || echo "note: no Config/Secrets.xcconfig, so Spotify sign-in and Last.fm are off in this build"

xcodegen generate --quiet
rm -rf "$OUT"
mkdir -p "$OUT"

xcodebuild -project Spotifriend.xcodeproj -scheme SpotifriendMac -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build -quiet

APP="$DERIVED/Build/Products/Release/Echo.app"
codesign --verify --deep --strict "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Echo-mac.zip"

echo "Built $OUT/Echo-mac.zip ($(du -h "$OUT/Echo-mac.zip" | cut -f1)), $(lipo -archs "$APP/Contents/MacOS/Echo")"
