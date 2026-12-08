#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE="${GITHUB_WORKSPACE:-$PROJECT_ROOT}"
STAGING_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/homeintosh-dmg-contents"
BACKGROUND="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/homeintosh-dmg-background.png"

rm -rf "$STAGING_DIR" "$WORKSPACE/Homeintosh-macos-intel.dmg"
mkdir -p "$STAGING_DIR"
cp -R "$PROJECT_ROOT/macos/build/Homeintosh.app" "$STAGING_DIR/Homeintosh.app"

swift "$SCRIPT_DIR/dmg-background.swift" "$BACKGROUND"

create-dmg \
  --volname "Homeintosh" \
  --volicon "$PROJECT_ROOT/macos/Resources/AppIcon.icns" \
  --background "$BACKGROUND" \
  --window-pos 240 80 \
  --window-size 640 640 \
  --icon-size 112 \
  --icon "Homeintosh.app" 160 350 \
  --hide-extension "Homeintosh.app" \
  --app-drop-link 480 350 \
  --app-drop-link-name "Aplicaciones" \
  --text-size 13 \
  --no-internet-enable \
  "$WORKSPACE/Homeintosh-macos-intel.dmg" \
  "$STAGING_DIR"
