#!/usr/bin/env python3
"""Ask the previous DMG's signed-feed updater which version this Mac should receive."""
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import uuid
from disk_image import mounted

source = Path(__file__).with_suffix('.swift')
with tempfile.TemporaryDirectory(prefix='HeyBuds-update-check-') as scratch, mounted(Path(sys.argv[1])) as image:
    previous = image / 'HeyBuds.app/Contents'
    contents = Path(scratch) / 'UpdateCheck.app/Contents'
    (contents / 'MacOS').mkdir(parents=True)
    subprocess.run(['ditto', previous / 'Frameworks', contents / 'Frameworks'], check=True)
    info = plistlib.loads((previous / 'Info.plist').read_bytes())
    assert info['SURequireSignedFeed'] and info['SUVerifyUpdateBeforeExtraction']
    info['CFBundleIdentifier'] = 'org.heybuds.update-check.' + uuid.uuid4().hex
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    executable = contents / 'MacOS' / info['CFBundleExecutable']
    subprocess.run(['swiftc', '-parse-as-library', '-target', 'arm64-apple-macosx15.0', source,
                    '-F', contents / 'Frameworks', '-framework', 'Sparkle', '-Xlinker', '-rpath',
                    '-Xlinker', '@executable_path/../Frameworks', '-o', executable], check=True)
    subprocess.run(['codesign', '--force', '--sign', '-', contents.parent], check=True)
    subprocess.run([executable, sys.argv[2]], timeout=75, check=True)
