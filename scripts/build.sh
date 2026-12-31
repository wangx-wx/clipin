#!/usr/bin/env bash
# Release 构建并打包 dist/Clipin.app。优先用本机稳定自签名证书
# （scripts/setup-signing.sh 创建），签名不变则屏幕录制授权跨重编保留；
# 无证书时回落 ad-hoc（CI 等环境），每次重编需重新授权。
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)"

APP_DIR="dist/Clipin.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH/Clipin" "$APP_DIR/Contents/MacOS/Clipin"
if [ -f "Assets/AppIcon.icns" ]; then
    cp "Assets/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

VERSION="${CLIPIN_VERSION:-0.1.0}"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Clipin</string>
    <key>CFBundleDisplayName</key>
    <string>Clipin</string>
    <key>CFBundleIdentifier</key>
    <string>com.wangx.clipin</string>
    <key>CFBundleExecutable</key>
    <string>Clipin</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Clipin.</string>
</dict>
</plist>
PLIST

IDENTITY="${CLIPIN_SIGN_IDENTITY:-Clipin Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
    codesign --force --deep --sign "$IDENTITY" "$APP_DIR"
    echo "Built $APP_DIR (signed: $IDENTITY)"
else
    codesign --force --deep --sign - "$APP_DIR"
    echo "Built $APP_DIR (ad-hoc; run scripts/setup-signing.sh for stable signing)"
fi
