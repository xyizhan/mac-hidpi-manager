#!/usr/bin/env bash
set -euo pipefail

# Build HiDPI Manager.app cleanly into ./dist/ without touching /Applications.
# Usage:
#   ./scripts/build-app.sh              # Build for current host architecture
#   ./scripts/build-app.sh --universal  # Build Universal Binary (arm64 + x86_64)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_SRC="$REPO_ROOT/app"
APP_NAME="HiDPI Manager"
BUNDLE_ID="io.github.mac-hidpi-manager"
VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUM="${APP_BUILD:-1}"
UNIVERSAL=false

if [[ "${1:-}" == "--universal" ]]; then
  UNIVERSAL=true
fi

DIST_APP="$REPO_ROOT/dist/$APP_NAME.app"
BUILD_TMP="$REPO_ROOT/.build"

rm -rf "$BUILD_TMP" "$DIST_APP"
mkdir -p "$BUILD_TMP" "$DIST_APP/Contents/MacOS" "$DIST_APP/Contents/Resources"

SOURCES=(
  "$APP_SRC/Sources/DisplayEngine.swift"
  "$APP_SRC/Sources/AppViews.swift"
)

FRAMEWORKS=(
  -framework AppKit
  -framework SwiftUI
  -framework CoreGraphics
  -framework ServiceManagement
)

if [[ "$UNIVERSAL" == "true" ]]; then
  echo "[1/4] 编译 Universal Binary (arm64 + x86_64)..."
  swiftc -O -target arm64-apple-macosx14.0 "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$BUILD_TMP/app-arm64"
  swiftc -O -target x86_64-apple-macosx14.0 "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$BUILD_TMP/app-x86_64"
  lipo -create "$BUILD_TMP/app-arm64" "$BUILD_TMP/app-x86_64" -output "$DIST_APP/Contents/MacOS/$APP_NAME"
else
  HOST_ARCH="$(uname -m)"
  echo "[1/4] 编译本机架构 ($HOST_ARCH)..."
  swiftc -O -target "${HOST_ARCH}-apple-macosx14.0" "${FRAMEWORKS[@]}" "${SOURCES[@]}" \
    -o "$DIST_APP/Contents/MacOS/$APP_NAME"
fi

echo "[2/4] 生成应用图标..."
swiftc -O -framework AppKit "$APP_SRC/make_icon.swift" -o "$BUILD_TMP/make_icon"
"$BUILD_TMP/make_icon" "$BUILD_TMP/AppIcon.iconset"
iconutil -c icns "$BUILD_TMP/AppIcon.iconset" -o "$DIST_APP/Contents/Resources/AppIcon.icns"

echo "[3/4] 写入 Info.plist..."
cat > "$DIST_APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUM</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "[4/4] 规范权限并签名..."
chmod -R a+rX "$DIST_APP"
codesign --force --deep --sign - "$DIST_APP"
codesign --verify --deep --strict "$DIST_APP"
rm -rf "$BUILD_TMP"

echo "✅ 构建完成: $DIST_APP"
lipo -info "$DIST_APP/Contents/MacOS/$APP_NAME"
