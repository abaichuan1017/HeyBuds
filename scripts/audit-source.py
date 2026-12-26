#!/usr/bin/env python3
"""Audit the exact public package; no access to user preferences or hardware."""
import hashlib
import json
import re
import importlib.util
from source_package import ROOT, public_files


# Keep the full catalog and provenance in sync, including small additions.
CATALOGS = {
    'DeviceModels': 137, 'EncoDeckModels': 1, 'OppoAdditions': 4,
    'MigratedModels': 71, 'BrandRevisions': 8, 'SonyModels': 3, 'ExpansionModels': 16,
    'DesktopModels': 39, 'DesktopRevisions': 9, 'XiaomiModels': 17,
    'AccessoryModels': 4, 'BaseusModels': 4,
}


def audit():
    files = public_files()
    errors = []
    private_path = re.compile(r'/(?:Users|home)/[A-Za-z0-9_.-]+/')
    address = re.compile(r'(?<![A-Fa-f0-9])(?:[A-Fa-f0-9]{2}:){5}[A-Fa-f0-9]{2}(?![A-Fa-f0-9])')
    for path in files:
        rel = path.relative_to(ROOT).as_posix()
        if path.suffix in {'.p12', '.pfx', '.pem', '.key', '.log', '.trace'} or path.name.startswith('.env'):
            errors.append(f'Private file type: {rel}')
        if path.suffix not in {'.swift', '.cs', '.py', '.sh', '.md', '.json', '.yml', '.yaml', '.txt', '.svg'} and path.name not in {'LICENSE', '.gitignore'}:
            continue
        text = path.read_text(encoding='utf-8-sig')
        if private_path.search(text) or address.search(text):
            errors.append(f'Local home path or raw device address: {rel}')
        for kind in ('RSA', 'EC', 'OPENSSH'):
            if '-----BEGIN ' + kind + ' PRIVATE KEY-----' in text:
                errors.append(f'Private-key block: {rel}')
        if path.suffix == '.json':
            def unique(pairs):
                result = {}
                for key, value in pairs:
                    if key in result:
                        raise ValueError(f'Duplicate JSON key in {rel}: {key}')
                    result[key] = value
                return result
            json.loads(text, object_pairs_hook=unique)
        if path.suffix == '.md':
            for link in re.findall(r'\[[^\]]*\]\(([^)]+)\)', text):
                target = link.split('#')[0]
                if not target or '://' in target or target.startswith('mailto:'):
                    continue
                if not (path.parent / target).exists():
                    errors.append(f'Broken relative link in {rel}: {target}')
    package = (ROOT / 'Package.swift').read_text()
    for module in ('HeyBuds', 'HeyBudsProtocol', 'HeyBudsBluetooth', 'HeyBudsKit', 'HeyBudsHelper', 'HeyBudsProbe'):
        if not (ROOT / 'Sources' / module).is_dir() or f'name: "{module}"' not in package:
            errors.append(f'Incorrect package module: {module}')
    build = (ROOT / 'scripts/build.sh').read_text()
    for old in ('EncoBar', 'EncoProtocol', 'EncoBluetooth', 'enco-probe', 'local.encobar.app'):
        if old in package or old in build:
            errors.append(f'Legacy branding remains in build metadata: {old}')
    version = re.search(r'static let version="([^"]+)"', (ROOT / 'Sources/HeyBudsKit/AppIdentity.swift').read_text()).group(1)
    if f'<key>CFBundleShortVersionString</key><string>{version}</string>' not in build:
        errors.append('Version mismatch in build.sh')
    if f'releases/download/v{version}/HeySoundHelper-arm64.dmg' not in (ROOT / 'Sources/HeyBudsKit/AppIdentity.swift').read_text():
        errors.append('Helper download URL must match this release')
    identity = (ROOT / 'Sources/HeyBudsKit/AppIdentity.swift').read_text()
    for key, plist in [('helperVersion', 'CFBundleShortVersionString'), ('helperBuild', 'CFBundleVersion')]:
        value = re.search(r'static let ' + key + r'="([0-9.]+)"', identity).group(1)
        if f"{plist}='{value}'" not in build:
            errors.append('Helper metadata mismatch for ' + key)
    resource_dir = ROOT / 'Sources/HeyBudsProtocol/Resources'
    rows = []
    for name, count in CATALOGS.items():
        catalog = json.loads((resource_dir / f'{name}.json').read_text())
        records = catalog.get('whiteList', catalog.get('models', []))
        if len(records) != count:
            errors.append(f'{name} record count changed without updating release scope')
        rows.extend(records)
    overlay = json.loads((resource_dir / 'EncoDeckModels.json').read_text())
    spec = importlib.util.spec_from_file_location('encodeck_import', ROOT / 'scripts/import-encodeck-x4.py')
    importer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(importer)
    if overlay != importer.catalog():
        errors.append('EncoDeck X4 catalog differs from its frozen source')
    if len({row['id'].casefold() for row in rows}) != len(rows):
        errors.append('Duplicate catalog identifiers')
    revisions = json.loads((resource_dir / 'BrandRevisions.json').read_text())['revisions']
    if not set(revisions).issubset({row['id'] for row in rows}):
        errors.append('Brand revision refers to an unknown model')
    upstream = json.loads((ROOT / 'docs/upstream-sources.json').read_text())
    attested = set(upstream['runtimeResourceSHA256'])
    bundled = {path.relative_to(ROOT).as_posix() for path in resource_dir.glob('*.json')
               if not path.name.startswith('SystemBattery-')}
    if bundled != attested:
        errors.append(f'Untracked catalog resources: {sorted(bundled ^ attested)}')
    resources = upstream['runtimeResourceSHA256'] | upstream['referenceResourceSHA256']
    for name, digest in resources.items():
        if hashlib.sha256((ROOT / name).read_bytes()).hexdigest() != digest:
            errors.append(f'Upstream resource changed: {name}')
    if errors:
        raise ValueError('\n'.join(errors))
    return files, version


if __name__ == '__main__':
    files, version = audit()
    print(f'Public source audit passed: HeyBuds {version}, {len(files)} files, {sum(CATALOGS.values())} catalog records.')
