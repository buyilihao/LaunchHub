#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "错误：Back2Launch 仅支持在 Apple Silicon Mac (macos / arm64) 上构建。" >&2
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

if [[ -n "${BACK2LAUNCH_BUILD_VERSION:-}" && -n "${BACK2LAUNCH_BUILD_NUMBER:-}" ]]; then
    APP_VERSION="$BACK2LAUNCH_BUILD_VERSION"
    APP_BUILD_NUMBER="$BACK2LAUNCH_BUILD_NUMBER"
else
    IFS=$'\n' read -r APP_VERSION APP_BUILD_NUMBER < <(read_version_pair)
fi

if [[ -n "${BACK2LAUNCH_SIGN_FINGERPRINT:-}" && -n "${BACK2LAUNCH_SIGN_KEYCHAIN:-}" ]]; then
    SIGN_FINGERPRINT="$BACK2LAUNCH_SIGN_FINGERPRINT"
    SIGN_KEYCHAIN="$BACK2LAUNCH_SIGN_KEYCHAIN"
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
BUILD_TEMP=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-artwork.XXXXXX")
trap 'rm -rf "$BUILD_TEMP"' EXIT
cp -R Resources/Icons "$BUILD_TEMP/IconMasters"
swiftc -swift-version 5 -target arm64-apple-macosx26.0 Sources/IconStyle.swift Sources/LauncherIcon.swift Tools/LauncherIconRenderer.swift Tools/GenerateIcon.swift -o "$BUILD_TEMP/generate-icon"
"$BUILD_TEMP/generate-icon" "$BUILD_TEMP/AppIcon.iconset"
iconutil -c icns "$BUILD_TEMP/AppIcon.iconset" -o "$BUILD_TEMP/AppIcon.icns"
swiftc -swift-version 5 -target arm64-apple-macosx26.0 -emit-library -module-name Back2LaunchpadDockTile Sources/IconStyle.swift Sources/LauncherIcon.swift DockPlugin/DockTilePlugin.swift -o "$BUILD_TEMP/Back2LaunchpadDockTile"
APP="$PWD/dist/Back2Launch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Back2Launch "$APP/Contents/MacOS/Back2Launch"
cp "$BUILD_TEMP/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Resources/Icons"
cp "$BUILD_TEMP"/RenderedIcons/*.png "$APP/Contents/Resources/Icons/"
PLUGIN="$APP/Contents/PlugIns/Back2LaunchpadDockTile.docktileplugin"
mkdir -p "$PLUGIN/Contents/MacOS" "$PLUGIN/Contents/Resources/Icons"
cp "$BUILD_TEMP"/RenderedIcons/*.png "$PLUGIN/Contents/Resources/Icons/"
cp "$BUILD_TEMP/Back2LaunchpadDockTile" "$PLUGIN/Contents/MacOS/Back2LaunchpadDockTile"
cat > "$PLUGIN/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Back2LaunchpadDockTile</string>
<key>CFBundleIdentifier</key><string>local.back2launch.Back2Launchpad.DockTile</string>
<key>CFBundleName</key><string>Back2LaunchpadDockTile</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleVersion</key><string>${APP_BUILD_NUMBER}</string>
<key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
<key>NSPrincipalClass</key><string>Back2LaunchpadDockTile</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Back2Launch</string>
<key>CFBundleIdentifier</key><string>local.back2launch.Back2Launchpad</string>
<key>CFBundleName</key><string>Back2Launch</string>
<key>CFBundleDisplayName</key><string>Back2Launch</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSDockTilePlugIn</key><string>Back2LaunchpadDockTile.docktileplugin</string>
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
    -r "=designated => anchor H\"${SIGN_FINGERPRINT}\" and identifier \"local.back2launch.Back2Launchpad.DockTile\"" \
    "$PLUGIN"
codesign --force --sign "$SIGN_FINGERPRINT" --keychain "$SIGN_KEYCHAIN" --timestamp=none \
    -r "=designated => anchor H\"${SIGN_FINGERPRINT}\" and identifier \"local.back2launch.Back2Launchpad\"" \
    "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"
