#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "错误：LaunchHub 仅支持在 Apple Silicon Mac (macos / arm64) 上构建。" >&2
    exit 1
fi

read_version_pair() {
    /usr/bin/python3 -B - "$PWD/config/release/version.json" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
if not path.is_file():
    raise SystemExit("缺少 config/release/version.json，无法确定应用版本号。")
data = json.loads(path.read_text(encoding="utf-8"))
print(data["version"])
print(data.get("build_number") or 1)
PY
}

if [[ -n "${LAUNCHHUB_BUILD_VERSION:-}" && -n "${LAUNCHHUB_BUILD_NUMBER:-}" ]]; then
    APP_VERSION="$LAUNCHHUB_BUILD_VERSION"
    APP_BUILD_NUMBER="$LAUNCHHUB_BUILD_NUMBER"
else
    IFS=$'\n' read -r APP_VERSION APP_BUILD_NUMBER < <(read_version_pair)
fi

if [[ -n "${LAUNCHHUB_SIGN_FINGERPRINT:-}" && -n "${LAUNCHHUB_SIGN_KEYCHAIN:-}" ]]; then
    SIGN_FINGERPRINT="$LAUNCHHUB_SIGN_FINGERPRINT"
    SIGN_KEYCHAIN="$LAUNCHHUB_SIGN_KEYCHAIN"
else
    IFS=$'\n' read -r SIGN_FINGERPRINT SIGN_KEYCHAIN < <(
        /usr/bin/python3 -B - "$PWD" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(root / "scripts/release_builder"))
from signing import resolve_signing
identity = resolve_signing(root, lambda *args, **kwargs: None)
print(identity.fingerprint)
print(identity.keychain)
PY
    )
fi

if [[ ! "$SIGN_FINGERPRINT" =~ ^[0-9A-F]{40}$ ]]; then
    echo "错误：无效的 40 位固定签名证书指纹，严禁降级为 ad-hoc 签名。" >&2
    exit 1
fi

swift build -c release --arch arm64
BUILD_TEMP=$(mktemp -d "${TMPDIR:-/tmp}/launchhub-artwork.XXXXXX")
trap 'rm -rf "$BUILD_TEMP"' EXIT
cp -R Resources/Icons "$BUILD_TEMP/IconMasters"
swiftc -swift-version 5 -target arm64-apple-macosx26.0 Sources/IconStyle.swift Sources/LauncherIcon.swift Tools/LauncherIconRenderer.swift Tools/GenerateIcon.swift -o "$BUILD_TEMP/generate-icon"
"$BUILD_TEMP/generate-icon" "$BUILD_TEMP/AppIcon.iconset"
# macOS 26 使用 Icon Composer 资源生成 Liquid Glass 图标及兼容 ICNS，避免旧式图标被系统再次套入底板。
mkdir -p "$BUILD_TEMP/IconResources"
xcrun actool "$PWD/Resources/AppIcon.icon" \
    --compile "$BUILD_TEMP/IconResources" \
    --app-icon AppIcon \
    --output-partial-info-plist "$BUILD_TEMP/IconResources/assetcatalog-generated-info.plist" \
    --minimum-deployment-target 26.0 --platform macosx --target-device mac \
    --errors --warnings --notices --output-format human-readable-text
swiftc -swift-version 5 -target arm64-apple-macosx26.0 -emit-library -module-name LaunchHubDockTile Sources/IconStyle.swift Sources/LauncherIcon.swift DockPlugin/DockTilePlugin.swift -o "$BUILD_TEMP/LaunchHubDockTile"
APP="$PWD/dist/LaunchHub.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/LaunchHub "$APP/Contents/MacOS/LaunchHub"
cp "$BUILD_TEMP/IconResources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$BUILD_TEMP/IconResources/Assets.car" "$APP/Contents/Resources/Assets.car"
mkdir -p "$APP/Contents/Resources/Icons"
cp "$BUILD_TEMP"/RenderedIcons/*.png "$APP/Contents/Resources/Icons/"
mkdir -p "$APP/Contents/Resources/Donate"
for code in WeChat.png alipay.jpg; do
    if [[ -f "assets/pay/$code" ]]; then
        cp "assets/pay/$code" "$APP/Contents/Resources/Donate/$code"
    else
        echo "警告：缺少 assets/pay/$code，关于页将不显示对应捐赠收款码。" >&2
    fi
done
PLUGIN="$APP/Contents/PlugIns/LaunchHubDockTile.docktileplugin"
mkdir -p "$PLUGIN/Contents/MacOS" "$PLUGIN/Contents/Resources/Icons"
cp "$BUILD_TEMP"/RenderedIcons/*.png "$PLUGIN/Contents/Resources/Icons/"
cp "$BUILD_TEMP/LaunchHubDockTile" "$PLUGIN/Contents/MacOS/LaunchHubDockTile"
cat > "$PLUGIN/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LaunchHubDockTile</string>
<key>CFBundleIdentifier</key><string>local.launchhub.LaunchHub.DockTile</string>
<key>CFBundleName</key><string>LaunchHubDockTile</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleVersion</key><string>${APP_BUILD_NUMBER}</string>
<key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
<key>NSPrincipalClass</key><string>LaunchHubDockTile</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LaunchHub</string>
<key>CFBundleIdentifier</key><string>local.launchhub.LaunchHub</string>
<key>CFBundleName</key><string>LaunchHub</string>
<key>CFBundleDisplayName</key><string>LaunchHub</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIconName</key><string>AppIcon</string>
<key>NSDockTilePlugIn</key><string>LaunchHubDockTile.docktileplugin</string>
<key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
<key>CFBundleVersion</key><string>${APP_BUILD_NUMBER}</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>在 Finder 中显示所选应用的原生简介窗口。</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST

# Sign inside-out using the pinned 40-char SHA-1 certificate (never --deep --force or ad-hoc).
codesign --force --sign "$SIGN_FINGERPRINT" --keychain "$SIGN_KEYCHAIN" --timestamp=none \
    -r "=designated => anchor H\"${SIGN_FINGERPRINT}\" and identifier \"local.launchhub.LaunchHub.DockTile\"" \
    "$PLUGIN"
codesign --force --sign "$SIGN_FINGERPRINT" --keychain "$SIGN_KEYCHAIN" --timestamp=none \
    -r "=designated => anchor H\"${SIGN_FINGERPRINT}\" and identifier \"local.launchhub.LaunchHub\"" \
    "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"
