#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
if [[ "$config" != release && "$config" != debug ]]; then echo 'Usage: bash scripts/build.sh [release|debug]' >&2; exit 2; fi
# Record the active SDK to keep the system Liquid Glass appearance.
sdk_version=$(xcrun --sdk macosx --show-sdk-version)
swift build -c "$config" --arch arm64 \
  -Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker "$sdk_version"
bin_dir=$(swift build -c "$config" --arch arm64 --show-bin-path)
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.HeyBuds-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/HeyBuds.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/HeyBuds" "$app/Contents/MacOS/HeyBuds"
if [[ "$config" == release ]]; then xcrun strip -S -x "$app/Contents/MacOS/HeyBuds"; fi
cp -R "$bin_dir/HeyBuds_HeyBudsProtocol.bundle" "$app/Contents/Resources/"
# Keep only the public image and minimal bundle metadata from the app resources.
mkdir -p "$app/Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/Resources"
cp "$bin_dir/HeyBuds_HeyBuds.bundle/Contents/Info.plist" "$app/Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/"
cp Sources/HeyBuds/Resources/GitHub.pdf "$app/Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/Resources/"
mkdir -p "$app/Contents/Frameworks"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"
# Keep the source catalogs readable; ship equivalent compact JSON in the app.
python3 - "$app/Contents/Resources/HeyBuds_HeyBudsProtocol.bundle" <<'PY'
import json
import pathlib
import sys
sources = {p.name: p for p in pathlib.Path('Sources/HeyBudsProtocol/Resources').glob('*.json')}
seen = set()
for path in pathlib.Path(sys.argv[1]).rglob('*.json'):
    if path.name not in sources:
        path.unlink()  # Also discard stale resources left by an incremental build.
        continue
    value = json.loads(path.read_text())
    assert value == json.loads(sources[path.name].read_text()), path.name
    path.write_text(json.dumps(value, ensure_ascii=False, separators=(',', ':')) + '\n')
    seen.add(path.name)
assert seen == sources.keys(), 'Missing runtime catalog'
PY
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp -R Licenses "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.heybuds.app</string>
<key>CFBundleExecutable</key><string>HeyBuds</string>
<key>CFBundleName</key><string>HeyBuds</string>
<key>CFBundleDisplayName</key><string>HeyBuds</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.4</string>
<key>CFBundleVersion</key><string>1400</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>CFBundleIconFile</key><string>HeyBuds.icns</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>SUFeedURL</key><string>https://raw.githubusercontent.com/abaichuan1017/HeyBuds/main/docs/appcast.xml</string>
<key>SUPublicEDKey</key><string>BsaMQHq82v0/YwPtqwjwuWBvyPjkUjHuk3nQ12sgC3U=</string>
<key>SURequireSignedFeed</key><true/>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SUEnableAutomaticChecks</key><false/>
<key>SUAllowsAutomaticUpdates</key><false/>
<key>SUSendProfileInfo</key><false/>
<key>LSUIElement</key><true/>
<key>HeyBudsSetupVersion</key><integer>1</integer>
<key>NSHighResolutionCapable</key><true/>
<key>NSBluetoothAlwaysUsageDescription</key><string>HeyBuds 通过蓝牙读取耳机电量，并控制降噪和音效。

HeyBuds uses Bluetooth to read earbud battery levels and control noise cancellation and sound.</string>
<key>NSHumanReadableCopyright</key><string>HeyBuds contributors. GPL-3.0-or-later. Includes attributed third-party code.</string>
</dict></plist>
PLIST
# Compile the layered icon when Xcode is installed. A compilation failure
# must stop the build instead of silently replacing the icon with an ICNS.
resources="$app/Contents/Resources"
if xcrun --find actool >/dev/null 2>&1; then
  mkdir "$stage/icon"
  xcrun --sdk macosx actool "$PWD/scripts/icons/HeyBuds.icon" \
    --compile "$stage/icon" --platform macosx --target-device mac \
    --minimum-deployment-target 26.0 --app-icon HeyBuds \
    --output-partial-info-plist "$stage/icon.plist" --warnings --notices
  test "$(plutil -extract CFBundleIconName raw "$stage/icon.plist")" = HeyBuds
  cp "$stage/icon/Assets.car" "$stage/icon/HeyBuds.icns" "$resources/"
  plutil -insert CFBundleIconName -string HeyBuds "$app/Contents/Info.plist"
else
  echo "Command Line Tools build: rendering the static HeyBuds icon."
  xcrun swift scripts/make-icon.swift "$stage/HeyBuds.iconset"
  iconutil -c icns "$stage/HeyBuds.iconset" -o "$resources/HeyBuds.icns"
fi
# The second GUI executable reuses only catalogs, icon and licenses.
helper="$stage/HeyBuds Helper.app"
mkdir -p "$helper/Contents/MacOS" "$helper/Contents/Resources"
cp "$bin_dir/HeyBudsHelper" "$helper/Contents/MacOS/"
if [[ "$config" == release ]]; then xcrun strip -S -x "$helper/Contents/MacOS/HeyBudsHelper"; fi
for item in HeyBuds_HeyBudsProtocol.bundle LICENSE THIRD_PARTY_NOTICES.md Licenses HeyBuds.icns Assets.car; do
  if [[ -e "$resources/$item" ]]; then cp -R "$resources/$item" "$helper/Contents/Resources/"; fi
done
python3 - "$app/Contents/Info.plist" "$helper/Contents/Info.plist" <<'PY'
import plistlib, sys
from pathlib import Path
main = plistlib.loads(Path(sys.argv[1]).read_bytes())
info = {key: value for key, value in main.items() if not key.startswith('SU') and key != 'LSUIElement'}
info.update(CFBundleIdentifier='local.heybuds.helper', CFBundleName='HeyBuds Helper',
            CFBundleDisplayName='HeyBuds Helper', CFBundleExecutable='HeyBudsHelper',
            NSBluetoothAlwaysUsageDescription='HeyBuds Helper 通过蓝牙测试耳机连接，按你的选择验证降噪及双设备连接等功能。\n\nHeyBuds Helper uses Bluetooth to test the connection and verify the controls you select.')
Path(sys.argv[2]).write_bytes(plistlib.dumps(info))
PY

package_app() {
  local bundle="$1" product="$2" identity="$3"
  local name
  name=$(basename "$bundle")
  plutil -lint "$bundle/Contents/Info.plist"
  codesign --force --sign "${HEYBUDS_SIGN_IDENTITY:--}" --identifier "$identity" "$bundle"
  codesign --verify --strict "$bundle"
  test "$(lipo -archs "$bundle/Contents/MacOS/$product")" = arm64
  python3 scripts/disk_image.py "$bundle" "$stage/$product-arm64.dmg"
  if [[ -e "dist/$name" ]]; then
    mkdir -p dist/backups
    mv "dist/$name" "dist/backups/$product-$(date +%Y%m%d-%H%M%S)-$$.app"
  fi
  mv "$bundle" "dist/$name"
  mv "$stage/$product-arm64.dmg" "dist/$product-arm64.dmg"
  echo "Built: $PWD/dist/$name"
}

package_app "$app" HeyBuds local.heybuds.app
package_app "$helper" HeyBudsHelper local.heybuds.helper
