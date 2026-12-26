#!/usr/bin/env python3
"""Verify the distributable, including resource equivalence and DMG contents."""
import argparse
import hashlib
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
import json
import plistlib
import re
import subprocess
import os
from disk_image import mounted
from release_images import release_owner
from source_package import ROOT

def entries(directory):
    return {p.relative_to(directory).as_posix(): p for p in directory.rglob('*') if p.is_symlink() or p.is_file()}

def bytes_or_link(path):
    return os.readlink(path).encode() if path.is_symlink() else path.read_bytes()

def helper_release(root):
    identity = root / 'Sources/HeyBudsKit/AppIdentity.swift'
    text = identity.read_text() if identity.exists() else ''
    if 'static let helperVersion=' not in text:
        return None
    return tuple(re.search(r'static let ' + key + r'="([0-9.]+)"', text).group(1)
                 for key in ('helperVersion', 'helperBuild'))


def check_app(helper, app, expected_info, root, local):
    product = 'HeyBudsHelper' if helper else 'HeyBuds'
    assert app.is_dir() and not app.is_symlink()
    resources = app / 'Contents/Resources'
    bundle = resources / 'HeyBuds_HeyBudsProtocol.bundle'
    expected = {p.name: p for p in (root / 'Sources/HeyBudsProtocol/Resources').glob('*.json')}
    actual = {p.name: p for p in bundle.rglob('*.json')}
    assert expected and actual.keys() == expected.keys(), 'Unexpected or missing runtime catalogs'
    for name, path in actual.items():
        assert path == bundle / 'Contents/Resources' / name
        assert path.read_bytes() == compact(expected[name].read_bytes()), name
    license_files = tuple('Licenses/' + p.name for p in sorted((root / 'Licenses').glob('*.txt')))
    for name in ('LICENSE', 'THIRD_PARTY_NOTICES.md') + license_files:
        assert (resources / name).read_bytes() == (root / name).read_bytes(), name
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
        assert (resources / 'Assets.car').stat().st_size > 0
    if local and 'CFBundleIconName' in info:
        catalog = json.loads(subprocess.check_output(['xcrun', 'assetutil', '--info', resources / 'Assets.car']))
        stacks = [entry for entry in catalog if entry.get('AssetType') == 'IconImageStack'
                  and entry.get('Name') == info['CFBundleIconName'] and entry.get('LayerCount', 0) >= 2]
        appearances = {item.get('Appearance', '') for item in stacks}
        assert {'NSAppearanceNameAqua', 'NSAppearanceNameDarkAqua', 'ISAppearanceTintable'} <= appearances, appearances
        print('Layered HeyBuds icon:', sorted(appearances), 'layers:', [item['LayerCount'] for item in stacks])


    split = 'HeyBudsSetupVersion' in expected_info
    identity = 'Sources/HeyBudsKit/AppIdentity.swift' if split else 'Sources/HeyBuds/AppIdentity.swift'
    version = re.search(r'static let version="([^"]+)"', (root / identity).read_text()).group(1)
    separate = helper_release(root) if helper else None
    assert version == expected_info['CFBundleShortVersionString']
    expected_pair = separate or (version, expected_info['CFBundleVersion'])
    assert (info['CFBundleShortVersionString'], info['CFBundleVersion']) == expected_pair
    assert info['CFBundleName'] == info['CFBundleDisplayName'] == app.stem
    assert info['LSMinimumSystemVersion'] == expected_info['LSMinimumSystemVersion']
    assert info['CFBundleExecutable'] == product
    assert info['CFBundlePackageType'] == 'APPL'
    assert info['NSBluetoothAlwaysUsageDescription'].strip()
    assert {k for k in info if k.endswith('UsageDescription')} == {'NSBluetoothAlwaysUsageDescription'}
    if split:
        assert info['HeyBudsSetupVersion'] == expected_info['HeyBudsSetupVersion'] == 1
    if helper:
        assert app.stem in info['NSBluetoothAlwaysUsageDescription']
        assert info['CFBundleIdentifier'] == 'local.heybuds.helper'
        assert not info.get('LSUIElement') and not any(key.startswith('SU') for key in info)
        assert 'Sparkle' not in subprocess.check_output(['otool', '-L', app / 'Contents/MacOS' / product], text=True)
    else:
        allowed |= {'Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/Info.plist',
                    'Contents/Resources/HeyBuds_HeyBuds.bundle/Contents/Resources/GitHub.pdf'}
        # SwiftPM verifies the pinned binary artifact checksum. Embedded Sparkle must
        # match that artifact exactly, including its relative, in-bundle symlinks.
        upstream = root / '.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework'
        framework = app / 'Contents/Frameworks/Sparkle.framework'
        embedded = entries(framework)
        assert embedded and (framework / 'Sparkle').is_file()
        if local:
            original = entries(upstream)
            assert original.keys() == embedded.keys(), 'Sparkle bundle differs from the pinned artifact'
        for name, path in embedded.items():
            if local:
                assert path.is_symlink() == original[name].is_symlink() and bytes_or_link(path) == bytes_or_link(original[name]), name
            if path.is_symlink():
                assert not os.path.isabs(os.readlink(path))
                assert path.resolve().is_relative_to(framework.resolve()), 'Escaping framework symlink'
        allowed |= {'Contents/Frameworks/Sparkle.framework/' + name for name in embedded}
        assert (resources / 'HeyBuds_HeyBuds.bundle/Contents/Resources/GitHub.pdf').read_bytes() == (root / 'Sources/HeyBuds/Resources/GitHub.pdf').read_bytes()
        assert info['NSBluetoothAlwaysUsageDescription'] == expected_info['NSBluetoothAlwaysUsageDescription']
        assert info['CFBundleIdentifier'] == 'local.heybuds.app'
        assert info['LSUIElement'] is True
        build = int(info['CFBundleVersion'])
        owner = release_owner(build)
        assert info['SUFeedURL'] == f'https://raw.githubusercontent.com/{owner}/HeyBuds/main/docs/appcast.xml'
        assert info['SURequireSignedFeed'] is True and info['SUVerifyUpdateBeforeExtraction'] is True
        assert info['SUEnableAutomaticChecks'] is False and info['SUAllowsAutomaticUpdates'] is False
        assert info['SUSendProfileInfo'] is False
        import base64
        assert info['SUPublicEDKey'] == expected_info['SUPublicEDKey']
        assert len(base64.b64decode(info['SUPublicEDKey'], validate=True)) == 32
    files = entries(app)
    for name, path in files.items():
        if path.is_symlink():
            assert name.startswith('Contents/Frameworks/Sparkle.framework/'), name
    assert set(files) == allowed, f'Unexpected app contents: {set(files) ^ allowed}'
    assert subprocess.check_output(['lipo', '-archs', str(app / 'Contents/MacOS' / product)], text=True).strip() == 'arm64'
    build_metadata = subprocess.check_output(['xcrun', 'vtool', '-show-build', str(app / 'Contents/MacOS' / product)], text=True)
    minimum = re.escape(info['LSMinimumSystemVersion'])
    assert re.search(r'^\s*minos ' + minimum + r'\s*$', build_metadata, re.MULTILINE), 'Executable deployment target differs from Info.plist'
    linked_sdk = re.search(r'^\s*sdk ([\d.]+)\s*$', build_metadata, re.MULTILINE)
    assert linked_sdk and tuple(map(int, linked_sdk.group(1).split('.'))) >= (26, 0), 'Linked SDK would opt new systems into legacy UI behavior'
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    return files


def audit(helper, dist, expected_info, root=ROOT, local=True):
    product = 'HeyBudsHelper' if helper else 'HeyBuds'
    name = 'HeyBuds Helper.app' if helper else 'HeyBuds.app'
    if helper and helper_release(root):
        name, product = 'HeySound Helper.app', 'HeySoundHelper'
    image = dist / f'{product}-arm64.dmg'
    subprocess.run(['hdiutil', 'verify', '-quiet', str(image)], check=True)
    with mounted(image) as volume:
        app = (dist if local else volume) / name
        contents = {p.name for p in volume.iterdir()}
        assert contents == {app.name, 'Applications'}, 'Unexpected installer contents'
        assert (volume / 'Applications').is_symlink() and os.readlink(volume / 'Applications') == '/Applications'
        files = check_app(helper, app, expected_info, root, local)
        icon_hashes = {name: hashlib.sha256(path.read_bytes()).digest() for name, path in files.items()
                       if name in {'Contents/Resources/Assets.car', 'Contents/Resources/HeyBuds.icns'}}
        if not local:
            print('Verified', image.name, (helper_release(root) if helper else None) or (expected_info['CFBundleShortVersionString'], expected_info['CFBundleVersion']))
            return icon_hashes
        packaged = entries(volume / app.name)
        assert packaged.keys() == files.keys(), 'DMG contains extra or missing application files'
        for name, path in files.items():
            assert packaged[name].is_symlink() == path.is_symlink(), name
            assert bytes_or_link(packaged[name]) == bytes_or_link(path), name
            assert bool(packaged[name].stat().st_mode & 0o111) == bool(path.stat().st_mode & 0o111), name
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(volume / app.name)], check=True)
    print(f'{product} audit passed: {len(files)} files, {sum(p.stat().st_size for p in files.values())} app bytes, {image.stat().st_size} DMG bytes.')
    return icon_hashes


def compact(data):
    return (json.dumps(json.loads(data), ensure_ascii=False, separators=(',', ':')) + '\n').encode()


def manifest(script):
    raw = script.split(b"<<'PLIST'\n", 1)[1].split(b'\nPLIST\n', 1)[0]
    return plistlib.loads(raw)


def install(stage, dist):
    # All moves are on one filesystem. Save previous images as well as apps,
    # and restore the original set if any rename fails.
    if stage.parent != dist or not stage.name.startswith('.HeyBuds-build.'):
        raise ValueError('Expected the build staging directory under dist')
    names = ('HeyBuds.app', 'HeySound Helper.app', 'HeyBuds-arm64.dmg', 'HeySoundHelper-arm64.dmg')
    previous = names + ('HeyBuds Helper.app', 'HeyBudsHelper-arm64.dmg')
    backups = dist / 'backups'
    backups.mkdir(exist_ok=True)
    saved = []
    installed = []
    try:
        if any((dist / name).exists() for name in previous):
            backup = Path(tempfile.mkdtemp(dir=backups, prefix='previous-'))
            for name in previous:
                if (dist / name).exists():
                    (dist / name).rename(backup / name)
                    saved.append(name)
        for name in names:
            (stage / name).rename(dist / name)
            installed.append(name)
    except BaseException:
        for name in reversed(installed):
            (dist / name).rename(stage / name)
        for name in reversed(saved):
            (backup / name).rename(dist / name)
        raise
    print('Built both applications and disk images in', dist)


def verify_artifacts(dist, info, root):
    releases = dist.parent / 'releases'
    helper_image = 'HeySoundHelper-arm64.dmg' if helper_release(root) else 'HeyBudsHelper-arm64.dmg'
    expected = [dist / 'HeyBuds-arm64.dmg', dist / helper_image,
                releases / 'source-manifest.json', releases / f"HeyBuds-v{info['CFBundleShortVersionString']}-source.zip"]
    lines = (releases / 'SHA256SUMS').read_text().splitlines()
    assert sorted(lines) == sorted(hashlib.sha256(path.read_bytes()).hexdigest() + '  ' + path.name
                                   for path in expected), 'Downloaded artifact checksums differ from the build'


def verify_live_feed(dist, tag, info, filename='HeyBuds-arm64.dmg'):
    feed = dist / 'live-appcast.xml'
    version = info['CFBundleShortVersionString']
    verify = ['swift', str(ROOT / 'scripts/verify-update.swift'), str(feed)]
    subprocess.run(verify + ['-', info['SUPublicEDKey']], check=True)
    ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
    build = int(info['CFBundleVersion'])
    owner = release_owner(build)
    url = f'https://github.com/{owner}/HeyBuds/releases/download/{tag}/{filename}'
    items = ET.parse(feed).findall('./channel/item')
    for item in items:
        if item.find('enclosure').get('url') == url:
            assert item.findtext(ns + 'version') == info['CFBundleVersion']
            assert item.findtext(ns + 'shortVersionString') == version
            subprocess.run(verify + [str(dist / filename), info['SUPublicEDKey'], 'build:' + info['CFBundleVersion']], check=True)
            return
    # Only superseded releases can be absent from their branch of the feed.
    newer = any(int(item.findtext(ns + 'version')) > int(info['CFBundleVersion'])
                and item.findtext(ns + 'minimumSystemVersion') == info['LSMinimumSystemVersion']
                for item in items)
    assert newer, 'Requested release is missing from the current update feed'
    print('Historical release. The live feed covers a newer build, so no archive signature was available.')


def main():
    if not __debug__:
        raise RuntimeError('Run the audit with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--install-stage', type=Path)
    parser.add_argument('--images', type=Path, help='Check downloaded disk images against a source snapshot')
    parser.add_argument('--snapshot', type=Path)
    parser.add_argument('--tag')
    args = parser.parse_args()
    if args.images:
        assert args.snapshot and not args.install_stage
        info = manifest((args.snapshot / 'scripts/build.sh').read_bytes())
        split = (args.snapshot / 'Sources/HeyBudsHelper/HeyBudsHelperApp.swift').is_file()
        assert split == ('HeyBudsSetupVersion' in info)
        if args.tag:
            version, build = info['CFBundleShortVersionString'], info['CFBundleVersion']
            if args.tag == 'classic-v1.0':
                from release_images import CLASSIC, inspect
                classic = inspect(args.images / CLASSIC)
                assert (version, build, info['LSMinimumSystemVersion']) == ('1.0', '32', '13.0')
                assert (classic.version, str(classic.build), classic.key) == (version, build, info['SUPublicEDKey'])
                verify_live_feed(args.images, 'v2.0', info, CLASSIC)
                return
            if args.tag == 'v2.0':
                from release_images import BUDS_IMAGES, CLASSIC, verify_suite
                classic = verify_suite(args.images, BUDS_IMAGES)[CLASSIC]
                classic_info = dict(info, CFBundleShortVersionString=classic.version,
                                    CFBundleVersion=str(classic.build), LSMinimumSystemVersion=classic.minimum)
                verify_live_feed(args.images, args.tag, classic_info, CLASSIC)
            assert args.tag in {f'v{version}', f'v{version}-build{build}'} or (
                args.tag == '0.6.9' and (version, build) == ('0.6.8', '31'))
            verify_live_feed(args.images, args.tag, info)
        else:
            verify_artifacts(args.images, info, args.snapshot)
        icons = audit(False, args.images, info, args.snapshot, local=False)
        if split:
            helper_icons = audit(True, args.images, info, args.snapshot, local=False)
            assert icons == helper_icons, 'App and Helper icons differ'
        return
    dist = ROOT / 'dist'
    source = args.install_stage.resolve() if args.install_stage else dist
    info = manifest((ROOT / 'scripts/build.sh').read_bytes())
    assert info['LSMinimumSystemVersion'] == '26.0' and info['HeyBudsSetupVersion'] == 1
    icons = audit(False, source, info)
    helper_icons = audit(True, source, info)
    assert icons == helper_icons, 'App and Helper icons differ'
    if args.install_stage:
        install(source, dist)


if __name__ == '__main__':
    main()
