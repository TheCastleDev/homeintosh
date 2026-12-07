#!/usr/bin/env bash
# Builds Homeintosh.app: SwiftUI front-end + bundled Rust daemon.
set -euo pipefail

cd "$(dirname "$0")"
MACOS_DIR="$PWD"
ROOT="$(cd .. && pwd)"
CONFIG="${CONFIG:-release}"
APP="$MACOS_DIR/build/Homeintosh.app"

echo "==> building SwiftUI app ($CONFIG)"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP_BIN="$BIN_DIR/Homeintosh"

if [[ ! -x "$APP_BIN" ]]; then
  echo "no Swift binary at $APP_BIN" >&2
  exit 1
fi

echo "==> building rust daemon"
if ! cargo build --manifest-path "$ROOT/Cargo.toml" -p homeintoshd --release; then
  echo "warning: cargo release build failed; trying debug binary" >&2
  cargo build --manifest-path "$ROOT/Cargo.toml" -p homeintoshd
fi
DAEMON=""
if [[ -x "$ROOT/target/release/homeintosh" ]]; then
  DAEMON="$ROOT/target/release/homeintosh"
elif [[ -x "$ROOT/target/debug/homeintosh" ]]; then
  DAEMON="$ROOT/target/debug/homeintosh"
fi

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$APP_BIN" "$APP/Contents/MacOS/Homeintosh"
cp "$MACOS_DIR/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -n "$DAEMON" ]]; then
  cp "$DAEMON" "$APP/Contents/Resources/homeintosh"
  chmod +x "$APP/Contents/Resources/homeintosh"
  echo "    bundled daemon: $DAEMON"
else
  echo "warning: no homeintosh daemon binary found; the app will rely on PATH" >&2
fi

if [[ -f "$MACOS_DIR/Resources/AppIcon.icns" ]]; then
  cp "$MACOS_DIR/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

echo "==> signing (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "built: $APP"
if [[ "${1:-}" == "--open" ]]; then
  open "$APP"
fi
