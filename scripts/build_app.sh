#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Monitors"
BIN_NAME="Monitors"
APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"

cd "$ROOT_DIR"

swift build -c release \
    -Xswiftc -Osize \
    -Xlinker -dead_strip

BIN_PATH="$(swift build -c release -Xswiftc -Osize -Xlinker -dead_strip --show-bin-path)/${BIN_NAME}"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}"
strip -rSTx "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

if [ -d "$ROOT_DIR/Resources/AppIcon.icon" ] && xcrun --find actool >/dev/null 2>&1; then
    xcrun actool "$ROOT_DIR/Resources/AppIcon.icon" \
        --compile "$APP_BUNDLE/Contents/Resources" \
        --app-icon AppIcon \
        --compress-pngs \
        --include-all-app-icons \
        --enable-on-demand-resources NO \
        --development-region en \
        --target-device mac \
        --minimum-deployment-target 15.0 \
        --platform macosx \
        --output-partial-info-plist "$ROOT_DIR/.build/AppIcon-Info.plist"
elif [ -f "$ROOT_DIR/assets/icon_mac.png" ]; then
    ICONSET="$ROOT_DIR/.build/AppIcon.iconset"
    rm -rf "$ICONSET"
    mkdir -p "$ICONSET"
    sips -z 16 16     "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_16x16.png" >/dev/null
    sips -z 32 32     "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
    sips -z 32 32     "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_32x32.png" >/dev/null
    sips -z 64 64     "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
    sips -z 128 128   "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_128x128.png" >/dev/null
    sips -z 256 256   "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_256x256.png" >/dev/null
    sips -z 512 512   "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$ROOT_DIR/assets/icon_mac.png" --out "$ICONSET/icon_512x512.png" >/dev/null
    cp "$ROOT_DIR/assets/icon_mac.png" "$ICONSET/icon_512x512@2x.png"
    iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
    rm -rf "$ICONSET"
fi

SIGN_IDENTITY="${CODESIGN_IDENTITY:-Monitors Code Signing}"
if security find-identity -v -p codesigning | grep -q "$SIGN_IDENTITY"; then
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    codesign --force --sign - "$APP_BUNDLE"
fi

echo "Built $APP_BUNDLE"
