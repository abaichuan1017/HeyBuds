#!/usr/bin/env python3
"""Create the signed update feed for an already-built release archive."""
from pathlib import Path
import argparse
import plistlib
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from disk_image import mounted

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--notes-file', type=Path, required=True)
parser.add_argument('--release-tag', help='GitHub tag for this archive; defaults to v plus its display version')
parser.add_argument('--previous-feed', type=Path, help='Current signed feed from main when maintaining an older tag')
args = parser.parse_args()
archive = ROOT / 'dist/HeyBuds-arm64.dmg'
with mounted(archive) as volume:
    contents = volume / 'HeyBuds.app/Contents'
    info = plistlib.loads((contents / 'Info.plist').read_bytes())
    architectures = subprocess.check_output(['lipo', '-archs', contents / 'MacOS/HeyBuds'], text=True).split()
version = re.search(r'static let version="([^"]+)"', (ROOT / 'Sources/HeyBudsKit/AppIdentity.swift').read_text()).group(1)
assert info['CFBundleIdentifier'] == 'local.heybuds.app' and info['CFBundleShortVersionString'] == version
tag = args.release_tag or f'v{version}'
assert tag in {f'v{version}', f'v{version}-build{info["CFBundleVersion"]}'}, 'Tag must match the signed application version and build'
tools = ROOT / '.build/artifacts/sparkle/Sparkle/bin'
public_key = subprocess.check_output([str(tools / 'generate_keys'), '--account', 'HeyBuds-updates', '-p'], text=True).strip()
assert public_key == info['SUPublicEDKey'], 'Signing account does not match the application public key'
signature = subprocess.check_output([str(tools / 'sign_update'), '--account', 'HeyBuds-updates', '-p', str(archive)], text=True).strip()
ns = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', ns)
feed = ROOT / 'docs/appcast.xml'
previous = args.previous_feed or feed
verifier = ['swift', str(ROOT / 'scripts/verify-update.swift')]
subprocess.run(verifier + [str(previous), '-', public_key], check=True)
minimum = info['LSMinimumSystemVersion']
modern = int(minimum.split('.')[0]) >= 26
other_items = [
    item for item in ET.parse(previous).findall('./channel/item')
    if (int(item.findtext(f'{{{ns}}}minimumSystemVersion').split('.')[0]) >= 26) != modern
]
root = ET.Element('rss', version='2.0')
channel = ET.SubElement(root, 'channel')
ET.SubElement(channel, 'title').text = 'HeyBuds'
item = ET.SubElement(channel, 'item')
ET.SubElement(item, 'title').text = 'HeyBuds ' + version
ET.SubElement(item, 'link').text = f'https://github.com/abaichuan1017/HeyBuds/releases/tag/{tag}'
ET.SubElement(item, f'{{{ns}}}version').text = info['CFBundleVersion']
ET.SubElement(item, f'{{{ns}}}shortVersionString').text = version
ET.SubElement(item, f'{{{ns}}}minimumSystemVersion').text = minimum
if not modern:
    ET.SubElement(item, f'{{{ns}}}maximumSystemVersion').text = '15.99.99'
elif architectures == ['arm64']:
    ET.SubElement(item, f'{{{ns}}}hardwareRequirements').text = 'arm64'
notes = args.notes_file.read_text(encoding='utf-8').strip()
paragraphs = re.split(r'\n(?:[ \t]*\n)+', notes)
description = '\n'.join(
    ' '.join(line.strip() for line in paragraph.splitlines())
    for paragraph in paragraphs
)
ET.SubElement(item, 'description', {f'{{{ns}}}format': 'plain-text'}).text = description
ET.SubElement(item, 'enclosure', {
    'url': f'https://github.com/abaichuan1017/HeyBuds/releases/download/{tag}/HeyBuds-arm64.dmg',
    'length': str(archive.stat().st_size), 'type': 'application/octet-stream',
    f'{{{ns}}}edSignature': signature,
})
for other in other_items:
    if modern:
        channel.append(other)
    else:
        channel.insert(1, other)
ET.indent(root, space='  ')
with tempfile.TemporaryDirectory(dir=feed.parent) as staging:
    candidate = Path(staging) / feed.name
    ET.ElementTree(root).write(candidate, encoding='utf-8', xml_declaration=True)
    subprocess.run([str(tools / 'sign_update'), '--account', 'HeyBuds-updates', str(candidate)], check=True)
    subprocess.run(verifier + [str(candidate), str(archive), public_key, version], check=True)
    if feed.exists():
        shutil.copymode(feed, candidate)
    candidate.replace(feed)
print(f'Prepared signed feed for HeyBuds {version}. Keep the archive unchanged after signing.')
