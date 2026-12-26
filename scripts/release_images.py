"""Read local distribution images without opening apps or changing release state."""
import argparse
from dataclasses import dataclass
import json
import re
from pathlib import Path
import plistlib
import subprocess
from disk_image import mounted

RELEASES = 'https://github.com/HeySound/HeyBuds/releases'
FEED = 'https://raw.githubusercontent.com/HeySound/HeyBuds/main/docs/appcast.xml'
MODERN = 'HeyBuds-arm64.dmg'
CLASSIC = 'HeyBudsClassic-universal.dmg'
HELPER = 'HeySoundHelper-arm64.dmg'
SPEAKER = 'HeySpeaker-arm64.dmg'
BUDS_IMAGES = (MODERN, CLASSIC, HELPER)
IMAGES = (*BUDS_IMAGES, SPEAKER)
BUDS_URL = RELEASES + '/download/v2.0/'
SPEAKER_URL = 'https://github.com/HeySound/HeySpeaker/releases/download/v0.3/' + SPEAKER


def release_owner(build: int) -> str:
    # The last pre-transfer releases used builds 31 (Classic) and 1402 (modern).
    return 'abaichuan1017' if build < 32 or 1000 <= build < 2000 else 'HeySound'


@dataclass(frozen=True)
class Product:
    name: str
    version: str
    build: int
    minimum: str
    key: str


def inspect(path: Path) -> Product:
    if not path.is_file() or path.is_symlink() or path.name not in IMAGES:
        raise ValueError(f'Expected a distribution image, got {path.name}')
    classic = path.name == CLASSIC
    app, display, executable, identity = {
        MODERN: ('HeyBuds', 'HeyBuds', 'HeyBuds', 'local.heybuds.app'),
        CLASSIC: ('HeyBuds', 'HeyBuds Classic', 'HeyBuds', 'local.heybuds.app'),
        HELPER: ('HeySound Helper', 'HeySound Helper', 'HeyBudsHelper', 'local.heybuds.helper'),
        SPEAKER: ('HeySpeaker', 'HeySpeaker', 'HeySpeaker', 'local.heyspeaker.app'),
    }[path.name]
    subprocess.run(['hdiutil', 'verify', '-quiet', path], check=True)
    with mounted(path) as volume:
        bundle = volume / (app + '.app')
        if bundle.is_symlink() or [p.name for p in volume.glob('*.app')] != [bundle.name]:
            raise ValueError(f'Unexpected application in {path.name}')
        subprocess.run(['codesign', '--verify', '--strict', '--deep', '--all-architectures', bundle], check=True)
        contents = bundle / 'Contents'
        info = plistlib.loads((contents / 'Info.plist').read_bytes())
        expected = {'CFBundleIdentifier': identity, 'CFBundleExecutable': executable,
                    'CFBundleDisplayName': display, 'LSMinimumSystemVersion': '13.0' if classic else '26.0'}
        if any(info.get(k) != v for k, v in expected.items()):
            raise ValueError(f'Unexpected bundle identity in {path.name}')
        architectures = subprocess.check_output(['lipo', '-archs', contents / 'MacOS' / executable], text=True)
        if set(architectures.split()) != ({'arm64', 'x86_64'} if classic else {'arm64'}):
            raise ValueError(f'Wrong architecture in {path.name}')
        build = int(info['CFBundleVersion'])
        if path.name in (MODERN, CLASSIC):
            if not (info['SUFeedURL'] == FEED and info['SURequireSignedFeed'] is True
                    and info['SUVerifyUpdateBeforeExtraction'] is True and info['SUPublicEDKey']):
                raise ValueError('Unexpected updater settings')
            if not (32 <= build < 1000 if classic else build >= 1000):
                raise ValueError('Invalid updater build range')
        elif any(k.startswith('SU') for k in info):
            raise ValueError('Unexpected updater in a separate product')
        return Product(display, info['CFBundleShortVersionString'], build, info['LSMinimumSystemVersion'],
                       info.get('SUPublicEDKey', ''))


# The combined download guide spans two repositories. Only the first three
# images are release assets in HeySound/HeyBuds.
SUITE = {MODERN: ('2.0', 2000), CLASSIC: ('1.0', 32), HELPER: ('1.0', 1500), SPEAKER: ('0.3', 4)}


def verify_links(text: str, *, speaker=False):
    links = re.findall(r'https://github\.com/[^/\\\s]+/[^/\\\s]+/releases/download/[^\s)>"\x27]+', text)
    if speaker:
        if links.count(SPEAKER_URL) != 1 or set(links) - {SPEAKER_URL, BUDS_URL + HELPER}:
            raise ValueError('Unexpected speaker or Helper download URL')
    elif links != [BUDS_URL + name for name in BUDS_IMAGES] + [SPEAKER_URL]:
        raise ValueError('Expected HeyBuds, Classic, Helper and the independent HeySpeaker download in order')


def verify_notes(text: str, *, speaker=False):
    verify_links(text, speaker=speaker)
    product, config, image = ('heyspeaker', 'speaker-v1', SPEAKER) if speaker else ('heybuds', 'buds-v1', MODERN)
    expected = dict(product=product, version=SUITE[image][0], build=SUITE[image][1], config=config, asset=image)
    lines = [line for line in text.splitlines() if '<!-- heysound:' in line]
    if len(lines) != 1:
        raise ValueError('Missing or conflicting setup profile')
    line, = lines
    prefix, suffix = '<!-- heysound:v1 ', ' -->'
    if not line.startswith(prefix) or not line.endswith(suffix):
        raise ValueError('Malformed setup profile')
    payload = line[len(prefix):-len(suffix)]
    profile = json.loads(payload)
    if payload.count(':') != len(expected) or profile != expected or type(profile['build']) is not int:
        raise ValueError('Incompatible setup profile')


def verify_suite(directory: Path, names=IMAGES):
    if sorted(path.name for path in directory.glob('*.dmg')) != sorted(names):
        raise ValueError('Unexpected distribution image set')
    products = {name: inspect(directory / name) for name in names}
    for name, product in products.items():
        if (product.version, product.build) != SUITE[name]:
            raise ValueError(f'Unexpected version in {name}')
    if products[MODERN].key != products[CLASSIC].key:
        raise ValueError('The Classic and modern update keys must match')
    return products


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Verify the four v2.0 images, download links and setup profiles.')
    parser.add_argument('directory', type=Path)
    parser.add_argument('--notes', type=Path, required=True)
    parser.add_argument('--speaker-notes', type=Path, required=True)
    parser.add_argument('--readme', type=Path, action='append', default=[])
    args = parser.parse_args()
    verify_notes(args.notes.read_text(encoding='utf-8'))
    verify_notes(args.speaker_notes.read_text(encoding='utf-8'), speaker=True)
    for path in args.readme:
        verify_links(path.read_text(encoding='utf-8'))
    for product in verify_suite(args.directory).values():
        print(f'{product.name} {product.version}, build {product.build}, macOS {product.minimum}')
