#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Sololab"
BUILD_MODE="${1:-debug}"

cd "$ROOT_DIR"

if [[ "$BUILD_MODE" == "release" ]]; then
  swift build -c release
  BIN_PATH="$ROOT_DIR/.build/release/$APP_NAME"
else
  swift build
  BIN_PATH="$ROOT_DIR/.build/debug/$APP_NAME"
fi

APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Sololab</string>
    <key>CFBundleIdentifier</key>
    <string>dev.sololab.workbench</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Sololab</string>
    <key>CFBundleDisplayName</key>
    <string>Sololab</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

echo "Built native app bundle at: $APP_BUNDLE"
if [[ "${NO_LAUNCH:-0}" != "1" ]]; then
  open -n "$APP_BUNDLE"
fi
