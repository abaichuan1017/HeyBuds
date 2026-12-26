#!/usr/bin/env python3
"""Prepare one or both HeyBuds updates. A preview never accesses signing credentials."""
import argparse
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from release_images import MODERN, CLASSIC, RELEASES, inspect

ROOT = Path(__file__).resolve().parents[1]
FEED = ROOT / 'docs/appcast.xml'
TOOLS = ROOT / '.build/artifacts/sparkle/Sparkle/bin'
VERIFY = ['swift', str(ROOT / 'scripts/verify-update.swift')]
NS = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', NS)
S = '{' + NS + '}'


def item_for(image, product, notes, tag, preview):
    item = ET.Element('item')
    ET.SubElement(item, 'title').text = f'{product.name} {product.version}'
    ET.SubElement(item, 'link').text = f'{RELEASES}/tag/{tag}'
    ET.SubElement(item, S+'version').text = str(product.build)
    ET.SubElement(item, S+'shortVersionString').text = product.version
    ET.SubElement(item, S+'minimumSystemVersion').text = product.minimum
    if image.name == CLASSIC:
        ET.SubElement(item, S+'maximumSystemVersion').text = '15.99.99'
    else:
        ET.SubElement(item, S+'hardwareRequirements').text = 'arm64'
    paragraphs = re.split(r'\n(?:[ \t]*\n)+', notes.read_text(encoding='utf-8').strip())
    if len(paragraphs) < 2 or not all(paragraph.strip() for paragraph in paragraphs):
        raise ValueError('Separate Chinese and English notes with a blank line')
    ET.SubElement(item, 'description', {S+'format': 'plain-text'}).text = '\n'.join(
        ' '.join(line.strip() for line in paragraph.splitlines()) for paragraph in paragraphs)
    attributes = {'url': f'{RELEASES}/download/{tag}/{image.name}',
                  'length': str(image.stat().st_size), 'type': 'application/octet-stream'}
    if not preview:
        attributes[S+'edSignature'] = subprocess.check_output(
            [TOOLS / 'sign_update', '--account', 'HeyBuds-updates', '-p', image], text=True).strip()
    ET.SubElement(item, 'enclosure', attributes)
    return item


def prepare(args):
    archives = {}
    if not args.classic_only:
        archives[MODERN] = (args.archive, inspect(args.archive), args.notes_file)
    if args.classic_archive:
        archives[CLASSIC] = (args.classic_archive, inspect(args.classic_archive),
                             args.notes_file if args.classic_only else args.classic_notes_file)
    if not archives or any(path.name != name or not notes or not notes.is_file()
                           for name, (path, _, notes) in archives.items()):
        raise ValueError('Provide the matching disk image and notes for each release')
    primary = next(iter(archives.values()))[1]
    if MODERN in archives:
        source = (ROOT / 'Sources/HeyBudsKit/AppIdentity.swift').read_text()
        if primary.version != re.search(r'static let version="([^"]+)"', source).group(1):
            raise ValueError('Modern source version differs from the installed image')
    base = ('classic-v' if args.classic_only else 'v') + primary.version
    tag = args.release_tag or base
    if tag not in {base, base + '-build' + str(primary.build)} or not re.fullmatch(r'(?:classic-)?v\d+(?:\.\d+){1,2}(?:-build\d+)?', tag):
        raise ValueError('Use a stable tag matching the primary application')
    key = primary.key
    pinned = re.search(r'<key>SUPublicEDKey</key><string>([^<]+)</string>', (ROOT / 'scripts/build.sh').read_text()).group(1)
    if key != pinned or any(product.key != key for _, product, _ in archives.values()):
        raise ValueError('Signing public keys differ')
    subprocess.run(VERIFY + [str(args.previous_feed), '-', key], check=True)
    existing = {}
    for item in ET.parse(args.previous_feed).findall('./channel/item'):
        line = MODERN if int(item.findtext(S+'minimumSystemVersion').split('.')[0]) >= 26 else CLASSIC
        existing[line] = item
        if line in archives and int(item.findtext(S+'version')) >= archives[line][1].build:
            raise ValueError(f'Build must increase for {line}')
    if not args.preview:
        signing_key = subprocess.check_output([TOOLS / 'generate_keys', '--account', 'HeyBuds-updates', '-p'], text=True).strip()
        if key != signing_key:
            raise ValueError('Wrong signing account')
    elif args.preview.resolve() in {FEED.resolve(), args.previous_feed.resolve()}:
        raise ValueError('A preview may not replace a signed feed')
    root = ET.Element('rss', version='2.0')
    channel = ET.SubElement(root, 'channel')
    ET.SubElement(channel, 'title').text = 'HeyBuds'
    for line in [MODERN, CLASSIC]:
        if line in archives:
            channel.append(item_for(*archives[line], tag, args.preview is not None))
        elif line in existing:
            channel.append(existing[line])
        else:
            raise ValueError('An update track is missing')
    ET.indent(root, space='  ')
    with tempfile.TemporaryDirectory(dir=FEED.parent) as staging:
        candidate = Path(staging) / FEED.name
        ET.ElementTree(root).write(candidate, encoding='utf-8', xml_declaration=True)
        if args.preview:
            args.preview.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(candidate, args.preview)
            print('Prepared an unsigned preview. The live feed was left unchanged.')
            return
        subprocess.run([TOOLS / 'sign_update', '--account', 'HeyBuds-updates', candidate], check=True)
        for image, product, _ in archives.values():
            subprocess.run(VERIFY + [str(candidate), str(image), key, 'build:' + str(product.build)], check=True)
        if FEED.exists():
            shutil.copymode(FEED, candidate)
        candidate.replace(FEED)
    print('Prepared and verified the signed feed. Keep the disk images unchanged.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path, default=ROOT/'dist'/MODERN)
    parser.add_argument('--notes-file', type=Path, required=True)
    parser.add_argument('--classic-archive', type=Path)
    parser.add_argument('--classic-notes-file', type=Path)
    parser.add_argument('--classic-only', action='store_true')
    parser.add_argument('--release-tag')
    parser.add_argument('--previous-feed', type=Path, default=FEED)
    parser.add_argument('--preview', type=Path, metavar='OUTPUT', help='Create unsigned XML outside the live feed')
    prepare(parser.parse_args())
