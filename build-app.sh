#!/bin/zsh
set -euo pipefail

cd "${0:A:h}"
out="$PWD/.app-build"
mkdir -p "$out"
stage="$(mktemp -d "$out/build.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Proximity Lock.app"
iconset="$stage/AppIcon.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"

xcrun swift build -c release --arch arm64 --arch x86_64
bin="$(xcrun swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
cp "$bin/ProximityLock" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
qlmanage -t -s 1024 -o "$stage" "$PWD/Assets/AppIcon.svg" >/dev/null
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$stage/AppIcon.svg.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((2 * size))" "$((2 * size))" "$stage/AppIcon.svg.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
architectures=" $(xcrun lipo -archs "$app/Contents/MacOS/ProximityLock") "
for arch in arm64 x86_64; do
    if [[ "$architectures" != *" $arch "* ]]; then
        echo "Missing $arch in$architectures" >&2
        exit 1
    fi
done
"$app/Contents/MacOS/ProximityLock" --replay

version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
zip="ProximityLock-macOS-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$zip"
(cd "$out" && shasum -a 256 "$zip" > SHA256SUMS)
# Only replace our own generated bundle after verification succeeds.
if [[ -e "$out/Proximity Lock.app" ]]; then
    mv "$out/Proximity Lock.app" "$stage/previous.app"
fi
mv "$app" "$out/Proximity Lock.app"
echo "$out/Proximity Lock.app"
echo "$out/$zip"
