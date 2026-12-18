#!/usr/bin/env python3
"""Describe release assets using the same file names as the draft workflow."""
import argparse
import hashlib
import json
import re
from pathlib import Path
import runpy
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('directory', type=Path)
folder = parser.parse_args().directory.resolve()
scripts = Path(__file__).resolve().parent
version = subprocess.check_output([sys.executable, scripts / 'release-version.py'], text=True).strip()
select_assets = runpy.run_path(str(scripts / 'create-release-draft.py'))['select_assets']
assets = []
for path in select_assets(folder, version, require_base=False):
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    assets.append({'file': path.name, 'bytes': path.stat().st_size, 'sha256': digest})
if not assets:
    parser.error('No release asset was produced.')


def availability(target):
    return 'ready' if any(target in a['file'] and '-backend-' not in a['file']
                          for a in assets) else 'requires-native-build'


manifest = {
    'version': version,
    'buildNumber': int(re.search(r'^version:\s*[^+\s]+\+(\d+)$',
                                 (scripts.parent / 'frontend/pubspec.yaml').read_text(), re.M).group(1)),
    'license': 'GPL-3.0-only',
    'published': False,
    'repository': None,
    'assets': assets,
    'desktopApplications': {
        'macOS': availability('-macos-'),
        'Ubuntu': availability('-ubuntu-'),
        'Windows': availability('-windows-'),
    },
    'windowsHostBridge': 'experimental-native-amd64' if any(
        '-backend-windows-amd64-' in a['file'] for a in assets) else 'not-included',
    'withoutPublisherCertificate': [a['file'] for a in assets if '-unsigned' in a['file']],
}
(folder / 'manifest.json').write_text(json.dumps(manifest, indent=2)+'\n')
print(f'{len(assets)} actual release assets recorded; no remote publication performed.')
