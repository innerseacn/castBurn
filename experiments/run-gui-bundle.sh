#!/bin/bash
# 开发用：把 SPM 编出来的 castburn 包成最小 .app 再启动。
# 为什么：裸二进制启动的 SwiftUI 应用没有 bundle id / Info.plist，
# 系统把它当 BackgroundOnly，`orca computer` 等自动化看不到窗口；
# 包一层 .app 经 LaunchServices 启动就是正常前台应用，方便 GUI 自动化测试
#（正规打包是规格里的独立阶段，这里只是 dev harness）。
#
# 用法：experiments/run-gui-bundle.sh [KEY=VALUE ...]
#   experiments/run-gui-bundle.sh CASTBURN_INDEV=experiments/work/fixture-ms.iso
# 环境变量经 Info.plist 的 LSEnvironment 传给应用（open 本身不传环境）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/experiments/work/CastBurnDev.app"

swift build --package-path "$ROOT" >/dev/null

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

ENV_XML=""
for kv in "$@"; do
  k="${kv%%=*}"
  v="${kv#*=}"
  ENV_XML+="<key>$k</key><string>$v</string>"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>dev.castburn.gui</string>
    <key>CFBundleName</key><string>castBurn</string>
    <key>CFBundleExecutable</key><string>castburn</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSEnvironment</key>
    <dict>$ENV_XML</dict>
</dict>
</plist>
PLIST

ln -sf "$ROOT/.build/debug/castburn" "$APP/Contents/MacOS/castburn"
open "$APP"
