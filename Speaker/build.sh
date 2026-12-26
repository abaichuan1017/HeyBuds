#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk=$(xcrun --sdk macosx --show-sdk-version)
swift build -c release --arch arm64 \
  -Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker "$sdk"
bin=$(swift build -c release --arch arm64 --show-bin-path)
mkdir -p ../dist
stage=$(mktemp -d "$PWD/.build/pack.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/HeySpeaker.app"
exe="$app/Contents/MacOS/HeySpeaker"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
cp "$bin/HeySpeaker" "$exe"
xcrun strip -S -x "$exe"
test "$(lipo -archs "$exe")" = arm64
if otool -L "$exe" | grep -iq sparkle; then exit 1; fi
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
cp ../LICENSE "$resources/"
xcrun swift tools/Icon.swift "$stage/HeySpeaker.iconset"
iconutil -c icns "$stage/HeySpeaker.iconset" -o "$resources/HeySpeaker.icns"
codesign --force --sign - --identifier local.heyspeaker.app "$app"
codesign --verify --strict "$app"
python3 ../scripts/disk_image.py "$app" ../dist/HeySpeaker-arm64.dmg
shasum -a 256 ../dist/HeySpeaker-arm64.dmg
