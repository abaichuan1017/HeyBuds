#!/usr/bin/env python3
"""Ask the previous DMG's signed-feed updater which version this Mac should receive."""
from pathlib import Path
import platform
import plistlib
import subprocess
import sys
import tempfile
import uuid
from disk_image import mounted
from release_images import release_owner

def checked_info(volume):
    app = volume / 'HeyBuds.app'
    subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if (info['CFBundleIdentifier'], info['CFBundleExecutable']) != ('local.heybuds.app', 'HeyBuds'):
        raise ValueError('Unexpected update application')
    return info


source = Path(__file__).with_suffix('.swift')
candidate = None
if len(sys.argv) > 3:
    with mounted(Path(sys.argv[3])) as target:
        candidate = checked_info(target)
subprocess.run(['hdiutil', 'verify', '-quiet', sys.argv[1]], check=True)
with tempfile.TemporaryDirectory(prefix='HeyBuds-update-check-') as scratch, mounted(Path(sys.argv[1])) as image:
    previous = image / 'HeyBuds.app/Contents'
    contents = Path(scratch) / 'UpdateCheck.app/Contents'
    (contents / 'MacOS').mkdir(parents=True)
    subprocess.run(['ditto', previous / 'Frameworks', contents / 'Frameworks'], check=True)
    info = checked_info(image)
    if candidate:
        assert info['SUPublicEDKey'] == candidate['SUPublicEDKey']
        for bundle in (info, candidate):
            build = int(bundle['CFBundleVersion'])
            owner = release_owner(build)
            assert bundle['SUFeedURL'] == f'https://raw.githubusercontent.com/{owner}/HeyBuds/main/docs/appcast.xml'
        # Keep the old client's own URL. Sparkle must still reach the feed after transfer.
        assert int(info['CFBundleVersion']) < int(candidate['CFBundleVersion'])
    if len(sys.argv) > 4:
        tag = sys.argv[4]
        version, build = info['CFBundleShortVersionString'], info['CFBundleVersion']
        if tag == 'classic-v1.0':
            assert (version, build) == ('1.0', '32')
        else:
            assert tag.lstrip('v') in {version, f'{version}-build{build}'} or (
                tag == '0.6.9' and (version, build) == ('0.6.8', '31'))
    assert info['SURequireSignedFeed'] and info['SUVerifyUpdateBeforeExtraction']
    info['CFBundleIdentifier'] = 'org.heybuds.update-check.' + uuid.uuid4().hex
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    executable = contents / 'MacOS' / info['CFBundleExecutable']
    subprocess.run(['swiftc', '-parse-as-library', '-target', f'{platform.machine()}-apple-macosx15.0', source,
                    '-F', contents / 'Frameworks', '-framework', 'Sparkle', '-Xlinker', '-rpath',
                    '-Xlinker', '@executable_path/../Frameworks', '-o', executable], check=True)
    subprocess.run(['codesign', '--force', '--sign', '-', contents.parent], check=True)
    args = [candidate['CFBundleVersion']] if candidate else []
    subprocess.run([executable, sys.argv[2], *args], timeout=75, check=True)
