#!/bin/bash
# Renders the app icon with a small Swift script and packs it into Resources/AppIcon.icns.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
source "$ROOT/scripts/swift-env.sh"
WORK="$(mktemp -d)"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

swift ${SWIFT_FIX_FLAGS[@]+"${SWIFT_FIX_FLAGS[@]}"} "$ROOT/scripts/make-icon.swift" "$WORK/icon-1024.png"

for size in 16 32 128 256 512; do
  sips -z $size $size "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
rm -rf "$WORK"
echo "✓ Wrote Resources/AppIcon.icns"
