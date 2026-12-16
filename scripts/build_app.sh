#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Monitors"
BIN_NAME="Monitors"
APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"

cd "$ROOT_DIR"

export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
echo "Using macOS SDK: $SDK_VERSION ($SDKROOT)"

swift build -c release \
    --sdk "$SDKROOT" \
    -Xswiftc -Osize \
    -Xlinker -dead_strip \
    -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$SDK_VERSION"

BIN_PATH="$(swift build -c release --sdk "$SDKROOT" -Xswiftc -Osize -Xlinker -dead_strip -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$SDK_VERSION" --show-bin-path)/${BIN_NAME}"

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
if security find-identity -p codesigning | grep -q "$SIGN_IDENTITY"; then
    codesign --force --deep --timestamp=none --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
    echo "Signed $APP_BUNDLE with $SIGN_IDENTITY"
else
    echo "WARNING: Identity '$SIGN_IDENTITY' not found; falling back to ad-hoc signing"
    codesign --force --sign - "$APP_BUNDLE"
fi
codesign -dv "$APP_BUNDLE" 2>&1 | grep -E "Authority|Signature|Identifier" || true
otool -l "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}" | grep -A 4 LC_BUILD_VERSION || true

echo "Built $APP_BUNDLE"
