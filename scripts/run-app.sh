#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../app"

profile=debug
name=SoloLab
bundle="$PWD/.build/$name.app"
version=0.1.10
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
    notary_profile="${SOLOLAB_NOTARY_PROFILE:-}"
    identity="${SOLOLAB_MAC_IDENTITY:-Apple Development:}"
    if [[ -n "$notary_profile" ]]; then
        identity="${SOLOLAB_MAC_IDENTITY:-Developer ID Application:}"
    fi
    [[ "$identity" != "-" ]] || { echo "Release 需要有效的签名身份" >&2; exit 1; }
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
cp "$bin/Sololab" "$bundle/Contents/MacOS/$name"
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
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppDataUsageDescription</key><string>在您授权当前会话使用 Chrome 后，浏览器工具需要读取 Chrome 的调试连接信息，以请求连接正在运行的浏览器。</string>
<key>NSMicrophoneUsageDescription</key><string>SoloLab 需要使用麦克风进行实时语音输入转写。</string>
<key>NSScreenCaptureUsageDescription</key><string>SoloLab 需要屏幕录制权限以截取屏幕画面进行标注、翻译或添加为对话附件。</string>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Merge '$icon_plist'" "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
if [[ "$profile" == release ]]; then
    timestamp=--timestamp=none
    if [[ -n "$notary_profile" || "$identity" == "Developer ID Application:"* ]]; then
        timestamp=--timestamp
    fi
    codesign --force --options runtime --entitlements "$PWD/Resources/Sololab.entitlements" "$timestamp" --sign "$identity" "$bundle"
    if [[ -n "$notary_profile" ]]; then
        signature="$(codesign -dv --verbose=4 "$bundle" 2>&1)"
        grep -q '^Authority=Developer ID Application:' <<< "$signature" || {
            echo "Apple 公证需要 Developer ID Application 签名" >&2
            exit 1
        }
    fi
else
    # Prefer a stable development identity so macOS can recognize rebuilt apps.
    identity="${SOLOLAB_MAC_IDENTITY:-}"
    if [[ -z "$identity" ]]; then
        identities=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2}' || true)
        if [[ "$identities" =~ ^[[:xdigit:]]{40}$ ]]; then
            identity="$identities"
        else
            echo "未找到唯一的 Apple Development 身份，使用临时签名。可设置 SOLOLAB_MAC_IDENTITY 指定证书。" >&2
            identity=-
        fi
    fi
    codesign --force --sign "$identity" "$bundle"
fi
codesign --verify --strict "$bundle"

if [[ "$profile" == release ]]; then
    arch="$(lipo -archs "$bundle/Contents/MacOS/$name")"
    image="$name-$version-${arch// /-}.dmg"
    ln -s /Applications "$stage/volume/Applications"
    hdiutil create -quiet -fs HFS+ -format UDZO -volname "$name $version" \
        -srcfolder "$stage/volume" "$stage/$image"
    codesign --force "$timestamp" --sign "$identity" "$stage/$image"
    if [[ -n "$notary_profile" ]]; then
        xcrun notarytool submit "$stage/$image" --keychain-profile "$notary_profile" --wait
        xcrun stapler staple "$stage/$image"
        xcrun stapler validate "$stage/$image"
        spctl --assess --type open --context context:primary-signature --verbose=2 "$stage/$image"
    else
        echo "仅签名，未提交 Apple 公证。" >&2
    fi
    codesign --verify --strict "$stage/$image"
    hdiutil verify -quiet "$stage/$image"
    mv -f "$stage/$image" "$package_dir/$image"
    echo "$package_dir/$image"
elif [[ "${1:-}" != "--build-only" ]]; then
    open -n "$bundle"
fi
