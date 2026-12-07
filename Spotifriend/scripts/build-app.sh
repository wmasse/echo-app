#!/bin/bash
# Builds Spotifriend.app into ./build using only the Xcode Command Line Tools.
# (Calls swiftc directly, so it works even when SwiftPM is unhappy. If you have full Xcode,
#  you can also just open Package.swift in Xcode and hit Run.)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/Spotifriend.app"
source "$ROOT/scripts/swift-env.sh"

SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done < <(find Sources/Spotifriend -name '*.swift' | sort)

ARCH="$(uname -m)"
mkdir -p "$ROOT/build" "$ROOT/.build/module-cache"

echo "▸ Compiling ${#SOURCES[@]} Swift files for $ARCH…"
swiftc \
  -parse-as-library \
  -O -whole-module-optimization \
  -module-name Spotifriend \
  -target "$ARCH-apple-macos14.0" \
  -sdk "$(xcrun --show-sdk-path)" \
  -module-cache-path "$ROOT/.build/module-cache" \
  ${SWIFT_FIX_FLAGS[@]+"${SWIFT_FIX_FLAGS[@]}"} \
  "${SOURCES[@]}" \
  -o "$ROOT/build/Spotifriend"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  echo "▸ Drawing app icon…"
  "$ROOT/scripts/make-icon.sh"
fi

echo "▸ Assembling app bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv "$ROOT/build/Spotifriend" "$APP/Contents/MacOS/Spotifriend"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "▸ Signing (ad-hoc)…"
codesign --force --sign - "$APP" >/dev/null

echo "✓ Built build/Spotifriend.app"
echo "  Open it with:  open build/Spotifriend.app"
