"""Audit a HeySpeaker DMG and optionally smoke-test its menu."""
from pathlib import Path
import plistlib
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / 'scripts'))
from disk_image import mounted

image = Path(sys.argv[1])
subprocess.run(['hdiutil', 'verify', '-quiet', str(image)], check=True)
with mounted(image) as volume:
    assert (volume / 'Applications').readlink() == Path('/Applications')
    app = volume / 'HeySpeaker.app'
    assert list(volume.glob('*.app')) == [app]
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    assert info == plistlib.loads((root / 'Speaker/Info.plist').read_bytes())
    assert info['CFBundleIdentifier'] == 'local.heyspeaker.app'
    assert not any(key.startswith('SU') for key in info)
    assert info['LSUIElement'] and info['NSBluetoothAlwaysUsageDescription']
    assert (app / 'Contents/Resources/HeySpeaker.icns').is_file()
    assert not (app / 'Contents/Frameworks').exists()
    binary = app / 'Contents/MacOS/HeySpeaker'
    assert subprocess.check_output(['lipo', '-archs', binary]).strip() == b'arm64'
    assert b'Sparkle' not in subprocess.check_output(['otool', '-L', binary])
    assert b'minos 26.0' in subprocess.check_output(['otool', '-l', binary])
    subprocess.run(['codesign', '--verify', '--strict', app], check=True)
    print(info['CFBundleName'], info['CFBundleShortVersionString'], info['CFBundleVersion'], binary.stat().st_size)
    if '--launch' in sys.argv:
        subprocess.run(['swift', root / 'Speaker/tools/Smoke.swift', app], check=True)
