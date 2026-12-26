#!/usr/bin/env python3
"""Verify the distributable, including resource equivalence and DMG contents."""
import json
import plistlib
import re
import subprocess
import os
from disk_image import mounted
from source_package import ROOT

def entries(directory):
    return {p.relative_to(directory).as_posix(): p for p in directory.rglob('*') if p.is_symlink() or p.is_file()}

def bytes_or_link(path):
    return os.readlink(path).encode() if path.is_symlink() else path.read_bytes()

def audit(helper):
    product = 'HeyBudsHelper' if helper else 'HeyBuds'
    app = ROOT / 'dist' / ('HeyBuds Helper.app' if helper else 'HeyBuds.app')
    resources = app / 'Contents/Resources'
    bundle = resources / 'HeyBuds_HeyBudsProtocol.bundle'
    expected = {p.name: p for p in (ROOT / 'Sources/HeyBudsProtocol/Resources').glob('*.json')}
    actual = {p.name: p for p in bundle.rglob('*.json')}
    assert actual.keys() == expected.keys(), 'Unexpected or missing runtime catalogs'
    for name, path in actual.items():
        assert json.loads(path.read_text()) == json.loads(expected[name].read_text()), name
    license_files = tuple('Licenses/' + p.name for p in sorted((ROOT / 'Licenses').glob('*.txt')))
    for name in ('LICENSE', 'THIRD_PARTY_NOTICES.md') + license_files:
        assert (resources / name).read_bytes() == (ROOT / name).read_bytes(), name
    allowed = {
        'Contents/Info.plist', f'Contents/MacOS/{product}', 'Contents/_CodeSignature/CodeResources',
        'Contents/Resources/HeyBuds.icns', 'Contents/Resources/LICENSE',
        'Contents/Resources/THIRD_PARTY_NOTICES.md', 'Contents/Resources/Licenses/Realme-MIT.txt',
        'Contents/Resources/Licenses/EncoDeck-GPL-3.0.txt',
        'Contents/Resources/Licenses/Sparkle.txt',
        'Contents/Resources/Licenses/Sony-MIT.txt',
        'Contents/Resources/HeyBuds_HeyBudsProtocol.bundle/Contents/Info.plist',
    } | {p.relative_to(app).as_posix() for p in actual.values()} | {'Contents/Resources/' + name for name in license_files}
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    assert info['CFBundleIconFile'] == 'HeyBuds.icns'
    icon = (resources / 'HeyBuds.icns').read_bytes()
    assert icon[:4] == b'icns' and int.from_bytes(icon[4:8], 'big') == len(icon) > 8
    if 'CFBundleIconName' in info:
        assert info['CFBundleIconName'] == 'HeyBuds'
        allowed.add('Contents/Resources/Assets.car')
        catalog = json.loads(subprocess.check_output(['xcrun', 'assetutil', '--info', resources / 'Assets.car']))
        stacks = [entry for entry in catalog if entry.get('AssetType') == 'IconImageStack'
                  and entry.get('Name') == info['CFBundleIconName'] and entry.get('LayerCount', 0) >= 2]
        appearances = {item.get('Appearance', '') for item in stacks}
        assert {'NSAppearanceNameAqua', 'NSAppearanceNameDarkAqua', 'ISAppearanceTintable'} <= appearances, appearances
        print('Layered HeyBuds icon:', sorted(appearances), 'layers:', [item['LayerCount'] for item in stacks])


    version = re.search(r'static let version="([^"]+)"', (ROOT / 'Sources/HeyBudsKit/AppIdentity.swift').read_text()).group(1)
    assert info['CFBundleShortVersionString'] == version
    assert info['LSMinimumSystemVersion'] == '26.0'
    assert info['CFBundleExecutable'] == product
    assert info['NSBluetoothAlwaysUsageDescription']
    assert info['HeyBudsSetupVersion'] == 1
    if helper:
        assert info['CFBundleIdentifier'] == 'local.heybuds.helper'
        assert not info.get('LSUIElement') and not any(key.startswith('SU') for key in info)
        assert 'Sparkle' not in subprocess.check_output(['otool', '-L', app / 'Contents/MacOS' / product], text=True)
    else:
        allowed |= {'Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/Info.plist',
                    'Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/Resources/GitHub.pdf'}
        # SwiftPM verifies the pinned binary artifact checksum. Embedded Sparkle must
        # match that artifact exactly, including its relative, in-bundle symlinks.
        upstream = ROOT / '.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework'
        framework = app / 'Contents/Frameworks/Sparkle.framework'
        original = entries(upstream)
        embedded = entries(framework)
        assert original.keys() == embedded.keys(), 'Sparkle bundle differs from the pinned artifact'
        for name, path in embedded.items():
            assert path.is_symlink() == original[name].is_symlink() and bytes_or_link(path) == bytes_or_link(original[name]), name
            if path.is_symlink():
                assert not os.path.isabs(os.readlink(path))
                assert path.resolve().is_relative_to(framework.resolve()), 'Escaping framework symlink'
        allowed |= {'Contents/Frameworks/Sparkle.framework/' + name for name in embedded}
        assert (resources / 'HeyBuds_HeyBuds.bundle/Contents/Resources/GitHub.pdf').read_bytes() == (ROOT / 'Sources/HeyBuds/Resources/GitHub.pdf').read_bytes()
        assert info['CFBundleIdentifier'] == 'local.heybuds.app'
        assert info['LSUIElement'] is True
        assert info['SUFeedURL'] == 'https://raw.githubusercontent.com/abaichuan1017/HeyBuds/main/docs/appcast.xml'
        assert info['SURequireSignedFeed'] is True and info['SUVerifyUpdateBeforeExtraction'] is True
        assert info['SUEnableAutomaticChecks'] is False and info['SUAllowsAutomaticUpdates'] is False
        assert info['SUSendProfileInfo'] is False
        import base64
        assert len(base64.b64decode(info['SUPublicEDKey'], validate=True)) == 32
    files = entries(app)
    assert set(files) == allowed, f'Unexpected app contents: {set(files) ^ allowed}'
    assert subprocess.check_output(['lipo', '-archs', str(app / 'Contents/MacOS' / product)], text=True).strip() == 'arm64'
    build_metadata = subprocess.check_output(['xcrun', 'vtool', '-show-build', str(app / 'Contents/MacOS' / product)], text=True)
    assert re.search(r'^\s*minos 26\.0\s*$', build_metadata, re.MULTILINE), 'Executable deployment target differs from Info.plist'
    linked_sdk = re.search(r'^\s*sdk ([\d.]+)\s*$', build_metadata, re.MULTILINE)
    assert linked_sdk and tuple(map(int, linked_sdk.group(1).split('.'))) >= (26, 0), 'Linked SDK would opt new systems into legacy UI behavior'
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    image = ROOT / f'dist/{product}-arm64.dmg'
    subprocess.run(['hdiutil', 'verify', '-quiet', str(image)], check=True)
    with mounted(image) as volume:
        contents = {p.name for p in volume.iterdir()}
        assert contents == {app.name, 'Applications'}, 'Unexpected installer contents'
        assert (volume / 'Applications').is_symlink() and os.readlink(volume / 'Applications') == '/Applications'
        packaged = entries(volume / app.name)
        assert packaged.keys() == files.keys(), 'DMG contains extra or missing application files'
        for name, path in files.items():
            assert packaged[name].is_symlink() == path.is_symlink(), name
            assert bytes_or_link(packaged[name]) == bytes_or_link(path), name
            assert bool(packaged[name].stat().st_mode & 0o111) == bool(path.stat().st_mode & 0o111), name
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(volume / app.name)], check=True)
    print(f'{product} audit passed: {len(files)} files, {sum(p.stat().st_size for p in files.values())} app bytes, {image.stat().st_size} DMG bytes.')

    return info['CFBundleVersion']

main_build = audit(False)
helper_build = audit(True)
assert main_build == helper_build, 'App and Helper builds must match'
