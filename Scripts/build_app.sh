#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/build/Black9.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"

rm -rf "$ROOT_DIR/build/OllaFast.app" "$ROOT_DIR/build/Laminar.app" "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

SDK_PATH="$(xcrun --show-sdk-path)"
MODULE_CACHE="/tmp/black9-swift-cache"
mkdir -p "$MODULE_CACHE"

swiftc \
  -O \
  -whole-module-optimization \
  -parse-as-library \
  -target arm64-apple-macosx15.0 \
  -sdk "$SDK_PATH" \
  -module-cache-path "$MODULE_CACHE" \
  -framework AppKit \
  -framework SwiftUI \
  -framework Foundation \
  -framework WebKit \
  "$ROOT_DIR"/Sources/Black9/*.swift \
  -o "$MACOS_DIR/Black9"

codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

echo "Built: $APP_DIR"
ls -lh "$MACOS_DIR/Black9"
