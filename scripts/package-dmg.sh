#!/usr/bin/env bash
# 零依赖打包可拖拽安装的 dist/Clipin-<version>-<arch>.dmg 及 .sha256 校验文件。
# 默认先执行 scripts/build.sh；传入 --skip-build 可直接打包已有 dist/Clipin.app。
set -euo pipefail
cd "$(dirname "$0")/.."

SKIP_BUILD=false
if [ "${1:-}" = "--skip-build" ]; then
    SKIP_BUILD=true
fi

APP_DIR="dist/Clipin.app"
if [ "$SKIP_BUILD" = false ] || [ ! -d "$APP_DIR" ]; then
    bash scripts/build.sh
fi

VERSION="${CLIPIN_VERSION:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")}"
ARCH="$(uname -m)"
DMG_NAME="Clipin-${VERSION}-${ARCH}.dmg"
DMG_PATH="dist/${DMG_NAME}"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_DIR" "$STAGE_DIR/Clipin.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH" "${DMG_PATH}.sha256"
hdiutil create \
    -volname "Clipin ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

(cd dist && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
echo "Packaged $DMG_PATH"
cat "${DMG_PATH}.sha256"
