#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOURCE_DIR="$SCRIPT_DIR/Resources"
ICONSET="$RESOURCE_DIR/AppIcon.iconset"
SOURCE="${TMPDIR:-/tmp}/homeintosh-app-icon.png"

mkdir -p "$RESOURCE_DIR"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
swift "$SCRIPT_DIR/generate-app-icon.swift" "$SOURCE"

for spec in "16:icon_16x16.png" "32:icon_16x16@2x.png" "32:icon_32x32.png" "64:icon_32x32@2x.png" "128:icon_128x128.png" "256:icon_128x128@2x.png" "256:icon_256x256.png" "512:icon_256x256@2x.png" "512:icon_512x512.png" "1024:icon_512x512@2x.png"; do
  size="${spec%%:*}"
  name="${spec#*:}"
  sips -z "$size" "$size" "$SOURCE" --out "$ICONSET/$name" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$RESOURCE_DIR/AppIcon.icns"
rm -rf "$ICONSET" "$SOURCE"
