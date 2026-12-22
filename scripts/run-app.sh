#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../app"
../scripts/build-core.sh
swift build
bin=$(swift build --show-bin-path)
bundle="$PWD/.build/Sololab.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
xcrun actool "$PWD/Resources/Sololab.icon" --compile "$bundle/Contents/Resources" \
    --app-icon Sololab --platform macosx --target-device mac --minimum-deployment-target 27.0 \
    --output-partial-info-plist "$PWD/.build/Sololab-Icon.plist" --output-format human-readable-text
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
/usr/libexec/PlistBuddy -c 'Merge .build/Sololab-Icon.plist' "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
if [[ "${1:-}" != "--build-only" ]]; then open -n "$bundle"; fi
