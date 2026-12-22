#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../app"

profile=debug
name=Sololab
bundle="$PWD/.build/$name.app"
version=0.1.0
build="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
usage() {
  echo "Usage: $0 [--build-only | --release [X.Y.Z]]" >&2
  exit 2
}
case "${1:-}" in
  ""|--build-only) [[ $# -le 1 ]] || usage ;;
  --release)
    [[ $# -le 2 ]] || usage
    version="${2:-$version}"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
    profile=release
    # The existing SoloLab.app and Sololab.app collide on a case-insensitive volume.
    name="Sololab Swift"
    package_dir="${SOLOLAB_PACKAGE_DIR:-$HOME/Downloads}"
    mkdir -p .build/packages "$package_dir"
    stage="$(mktemp -d "$PWD/.build/packages/stage.XXXXXX")"
    trap 'rm -rf "$stage"' EXIT
    bundle="$stage/volume/$name.app"
    ;;
  *) usage ;;
esac

../scripts/build-core.sh "$profile"
swift build -c "$profile" --product Sololab
bin=$(swift build -c "$profile" --show-bin-path)
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
icon_plist="$PWD/.build/Sololab-Icon-$profile.plist"
xcrun actool "$PWD/Resources/Sololab.icon" --compile "$bundle/Contents/Resources" \
    --app-icon Sololab --platform macosx --target-device mac --minimum-deployment-target 27.0 \
    --output-partial-info-plist "$icon_plist" --output-format human-readable-text
cp "$bin/Sololab" "$bundle/Contents/MacOS/Sololab"
rm -rf "$bundle/Contents/Resources/zh-Hans.lproj"
cp -R "$PWD/Resources/zh-Hans.lproj" "$bundle/Contents/Resources/zh-Hans.lproj"
# Keep the existing Swift app identifier so local installs inherit its preferences.
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string></array>
<key>CFBundleIdentifier</key><string>dev.sololab.swift.preview</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleExecutable</key><string>Sololab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Merge '$icon_plist'" "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

if [[ "$profile" == release ]]; then
    arch="$(lipo -archs "$bundle/Contents/MacOS/Sololab")"
    image="Sololab-Swift-$version-${arch// /-}.dmg"
    ln -s /Applications "$stage/volume/Applications"
    hdiutil create -quiet -fs HFS+ -format UDZO -volname "$name $version" \
        -srcfolder "$stage/volume" "$stage/$image"
    hdiutil verify -quiet "$stage/$image"
    mv -f "$stage/$image" "$package_dir/$image"
    echo "$package_dir/$image"
elif [[ "${1:-}" != "--build-only" ]]; then
    open -n "$bundle"
fi
