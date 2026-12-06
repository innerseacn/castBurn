#!/bin/bash
# 打包 castBurn.app：SPM release 构建 + 手工组装 bundle + ad-hoc 签名（无需 Xcode）。
# 产物: dist/castBurn.app —— 双击即可跑（工具链 PATH 由 RouteB.toolDirs 兜底，见 RouteB.swift）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 版本号唯一真源是 git tag：release.sh 把已算好的版本通过参数或 CASTBURN_VERSION 传进来。
# 本地直接打包（没有正式 tag）时用「最近 tag-dev+短 SHA」，不冒充正式版。
VERSION="${1:-${CASTBURN_VERSION:-}}"
if [ -z "$VERSION" ]; then
    BASE="$(git describe --tags --abbrev=0 2>/dev/null || echo 0.1.0)"
    VERSION="${BASE}-dev+$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
fi
if ! printf '%s' "$VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+'; then
    echo "版本号格式不对: ${VERSION}（应为 主.次.修订，可带 -dev+SHA 后缀）" >&2
    exit 1
fi

swift build -c release --product castburn
BIN="$(swift build --show-bin-path -c release)/castburn"

APP="$ROOT/dist/castBurn.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/castBurn"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleExecutable</key><string>castBurn</string>
    <key>CFBundleIdentifier</key><string>dev.castburn</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleName</key><string>castBurn</string>
    <key>CFBundleDisplayName</key><string>castBurn</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "已生成 ${APP}（版本 ${VERSION}）"
