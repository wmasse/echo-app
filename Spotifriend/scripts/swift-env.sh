#!/bin/bash
# Sourced by the build scripts. Works around a Command Line Tools glitch where a stale
# /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap (left over from an
# older install) redefines the SwiftBridging module and breaks every Swift build with
# "redefinition of module 'SwiftBridging'".
#
# The permanent fix is:  sudo rm /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap
# Until then we hide that one file from the compiler with a clang VFS overlay.

SWIFT_FIX_FLAGS=()
STALE_MAP="/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap"
NEW_MAP="/Library/Developer/CommandLineTools/usr/include/swift/bridging.modulemap"

if [ -f "$STALE_MAP" ] && [ -f "$NEW_MAP" ] && grep -q SwiftBridging "$STALE_MAP" 2>/dev/null; then
  FIX_DIR="${ROOT:-$(pwd)}/.build/clt-fix"
  mkdir -p "$FIX_DIR"
  : > "$FIX_DIR/empty.modulemap"
  cat > "$FIX_DIR/overlay.yaml" <<EOF
{
  "version": 0,
  "case-sensitive": "false",
  "roots": [
    {
      "type": "directory",
      "name": "/Library/Developer/CommandLineTools/usr/include/swift",
      "contents": [
        { "type": "file", "name": "module.modulemap", "external-contents": "$FIX_DIR/empty.modulemap" }
      ]
    }
  ]
}
EOF
  SWIFT_FIX_FLAGS=(-vfsoverlay "$FIX_DIR/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$FIX_DIR/overlay.yaml")
fi
