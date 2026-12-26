#!/usr/bin/env python3
"""Check release assets before mounting. The repository publishes only DMGs."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import quote
from release_images import CLASSIC, BUDS_IMAGES, verify_notes


def asset_bytes(endpoint, asset, image):
    data = image.read_bytes()
    if not data or asset['size'] != len(data) or asset['state'] != 'uploaded':
        raise ValueError(f'Incomplete release asset {image.name}')
    digest = asset.get('digest')
    if digest:
        if digest != 'sha256:' + hashlib.sha256(data).hexdigest():
            raise ValueError(f'GitHub digest mismatch for {image.name}')
    else:
        # Older assets lack digests. Fetch by immutable asset ID separately
        # from the tag/name download, and still require bundle verification.
        other = subprocess.check_output(['gh', 'api', '-H', 'Accept: application/octet-stream',
                                         f"{endpoint}/assets/{int(asset['id'])}"])
        if data != other:
            raise ValueError(f'GitHub asset ID mismatch for {image.name}')
        print('Compared with the asset ID download for', image.name)


def main(tag, snapshot, dist):
    classic = tag == 'classic-v1.0'
    if classic:
        tag = 'v2.0'
    if not re.fullmatch(r'(?:0\.6\.9|v\d+(?:\.\d+)+(?:-build\d+)?)', tag):
        raise ValueError('Invalid release tag')
    endpoint = 'repos/{owner}/{repo}/releases'
    release = json.loads(subprocess.check_output(['gh', 'api', endpoint + '/tags/' + quote(tag, safe='')]))
    if release['tag_name'] != tag or release['draft'] or release['prerelease']:
        raise ValueError('Unexpected release')
    names = ['HeyBuds-arm64.dmg']
    if tag == 'v2.0':
        verify_notes(release['body'])
        if sorted(item['name'] for item in release['assets']) != sorted(BUDS_IMAGES):
            raise ValueError('Release assets differ from the v2.0 product set')
        names = [CLASSIC] if classic else BUDS_IMAGES
    elif (snapshot / 'Sources/HeyBudsHelper/HeyBudsHelperApp.swift').is_file():
        independent = 'static let helperVersion=' in (snapshot / 'Sources/HeyBudsKit/AppIdentity.swift').read_text()
        names.append('HeySoundHelper-arm64.dmg' if independent else 'HeyBudsHelper-arm64.dmg')
        if sorted(item['name'] for item in release['assets']) != sorted(names):
            raise ValueError('Release assets differ from the expected product set')
    for name in names:
        asset, = [item for item in release['assets'] if item['name'] == name]
        subprocess.run(['gh', 'release', 'download', '--pattern', name, '--dir', dist, '--', tag], check=True)
        asset_bytes(endpoint, asset, dist / name)
    # Keep GitHub authentication confined to downloads. The next step uses
    # the key pinned in the source revision to verify the live signed feed.
    feed = subprocess.check_output(['gh', 'api', '-H', 'Accept: application/vnd.github.raw+json',
                                    'repos/{owner}/{repo}/contents/docs/appcast.xml?ref=main'])
    (dist / 'live-appcast.xml').write_bytes(feed)


if __name__ == '__main__':
    main(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
