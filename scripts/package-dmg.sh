#!/usr/bin/env bash
set -euo pipefail

# Package dist/HiDPI Manager.app into a distributable drag-to-Applications DMG + SHA256.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="HiDPI Manager"
VERSION="${APP_VERSION:-1.0.0}"
DIST_DIR="$REPO_ROOT/dist"
SRC_APP="$DIST_DIR/$APP_NAME.app"
STAGE_DIR="$REPO_ROOT/.build/dmg-stage"

if [[ ! -d "$SRC_APP" ]]; then
  echo "错误: 找不到 $SRC_APP，请先运行 ./scripts/build-app.sh --universal" >&2
  exit 1
fi

ARCH_TAG="universal"
if ! lipo -info "$SRC_APP/Contents/MacOS/$APP_NAME" 2>/dev/null | grep -q "arm64.*x86_64\|x86_64.*arm64"; then
  ARCH_TAG="$(uname -m)"
fi

DMG_NAME="HiDPI-Manager-v${VERSION}-${ARCH_TAG}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

rm -rf "$STAGE_DIR" "$DMG_PATH" "${DMG_PATH}.sha256"
mkdir -p "$STAGE_DIR"

cp -R "$SRC_APP" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "正在打包 DMG: $DMG_PATH ..."
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
rm -rf "$STAGE_DIR"

echo "✅ DMG 打包完成:"
echo "   镜像文件: $DMG_PATH"
echo "   校验文件: ${DMG_PATH}.sha256"
cat "${DMG_PATH}.sha256"
