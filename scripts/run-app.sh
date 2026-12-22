#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../app"
../scripts/build-core.sh
swift build
bin=$(swift build --show-bin-path)
bundle="$PWD/.build/Sololab.app"
mkdir -p "$bundle/Contents/MacOS"
cp "$bin/Sololab" "$bundle/Contents/MacOS/Sololab"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.sololab.swift.preview</string>
<key>CFBundleName</key><string>Sololab</string>
<key>CFBundleExecutable</key><string>Sololab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$bundle"
open -n "$bundle"
