#!/usr/bin/env python3
"""Create a draft from packaged assets. Publication remains a separate action."""
import hashlib
import os
import re
import subprocess
from pathlib import Path


def select_assets(folder, version, require_base=True):
    prefix = f'codex-bridge-{version}-'
    required = {'android.apk', 'source.tar.gz', 'backend-windows-amd64-unsigned.zip'}
    required.update(f'backend-{platform}.tar.gz' for platform in (
        'macos-arm64', 'macos-intel', 'ubuntu-amd64', 'ubuntu-arm64'))
    optional = {'ubuntu-amd64.deb', 'windows-amd64-setup.exe', 'windows-amd64-unsigned-setup.exe'}
    for arch in ('intel', 'arm64', 'universal'):
        optional.update({f'macos-{arch}.dmg', f'macos-{arch}-unsigned.zip'})
    files = []
    for suffix in sorted(required | optional):
        path = folder / (prefix + suffix)
        if path.is_symlink() or (path.exists() and (not path.is_file() or not path.stat().st_size)):
            raise ValueError(f'Invalid release file: {path.name}')
        if path.exists():
            files.append(path)
        elif require_base and suffix in required:
            raise ValueError(f'Missing release file: {path.name}')
    return files


def main():
    root = Path(__file__).resolve().parent.parent
    version = re.search(r'^version:\s*([^+\s]+)', (root/'frontend/pubspec.yaml').read_text(), re.M).group(1)
    tag = os.environ['RELEASE_TAG']
    repo = os.environ['GH_REPO']
    folder = Path(os.environ['RELEASE_ASSET_DIR'])
    if tag != 'v' + version or not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', repo):
        raise SystemExit('Invalid repository or version tag.')
    assets = select_assets(folder, version)
    checks = folder / 'SHA256SUMS'
    checks.write_text(''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n' for p in assets))
    notes = folder / 'release-notes.md'
    body = f'# Codex Bridge {version}\n\nGPL-3.0-only. Corresponding sources and SHA256 checksums are included.\n\n'
    body += 'The Android APK supports live updates while open. It includes no personal Firebase settings.\n\n'
    if any('-unsigned' in p.name for p in assets):
        body += ('Packages marked `unsigned` have no verified publisher certificate. '
                 'Check the source and SHA256 before opening. System policy may block them.\n\n')
    body += 'The experimental Windows x64 host runs natively. For Codex in WSL 2 use the Ubuntu host in that distribution.\n'
    notes.write_text(body)
    subprocess.run(['gh', 'release', 'create', tag, '--repo', repo, '--verify-tag', '--draft',
                    '--title', f'Codex Bridge {version}', '--notes-file', str(notes),
                    *map(str, assets), str(checks)], cwd=root, check=True)


if __name__ == '__main__':
    main()
