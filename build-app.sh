#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h}"
BUILD_DIR="$PROJECT_DIR/.app-build"
APP_DIR="$BUILD_DIR/Proximity Lock.app"
CONTENTS_DIR="$APP_DIR/Contents"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

cd "$PROJECT_DIR"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf "$APP_DIR"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$BIN_DIR/ProximityLock" "$CONTENTS_DIR/MacOS/ProximityLock"
cp "$PROJECT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"

rm -rf "$ICONSET_DIR" "$BUILD_DIR/AppIcon.svg.png"
mkdir -p "$ICONSET_DIR"
qlmanage -t -s 1024 -o "$BUILD_DIR" "$PROJECT_DIR/Assets/AppIcon.svg" >/dev/null 2>&1
for spec in \
    "16 icon_16x16.png" \
    "32 icon_16x16@2x.png" \
    "32 icon_32x32.png" \
    "64 icon_32x32@2x.png" \
    "128 icon_128x128.png" \
    "256 icon_128x128@2x.png" \
    "256 icon_256x256.png" \
    "512 icon_256x256@2x.png" \
    "512 icon_512x512.png" \
    "1024 icon_512x512@2x.png"; do
    size="${spec%% *}"
    name="${spec#* }"
    sips -z "$size" "$size" "$BUILD_DIR/AppIcon.svg.png" --out "$ICONSET_DIR/$name" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$CONTENTS_DIR/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
