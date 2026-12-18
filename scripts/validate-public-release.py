#!/usr/bin/env python3
"""Validate complete public bundles, including APK signatures and source availability."""
import argparse
import hashlib
import io
import os
import plistlib
import struct
import shutil
import subprocess
import tarfile
import re
import runpy
import zipfile
from pathlib import Path

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('directory',type=Path)
args=parser.parse_args();folder=args.directory.resolve()
scan = runpy.run_path(str(Path(__file__).with_name('export-source.py')))
values = scan['private_values']() | {str(Path.home()).lower().encode()}
version, build = re.search(r'^version:\s*([^+\s]+)\+(\d+)$', (Path(__file__).resolve().parents[1]/'frontend/pubspec.yaml').read_text(), re.M).groups()
prefix = f'codex-bridge-{version}-'
targets = {'macos-arm64', 'macos-intel', 'ubuntu-amd64', 'ubuntu-arm64'}
required = {prefix + 'backend-' + target + '.tar.gz' for target in targets}
windows_host = prefix + 'backend-windows-amd64-unsigned.zip'
required.update({prefix + 'source.tar.gz', prefix + 'android.apk', windows_host})
listed = set()
for line in (folder/'SHA256SUMS').read_text().splitlines():
    digest, name = line.split('  ', 1)
    if Path(name).name != name or name in listed or (folder/name).is_symlink():
        parser.error('Invalid or duplicate asset path.')
    listed.add(name)
    if hashlib.sha256((folder/name).read_bytes()).hexdigest() != digest:
        parser.error('Checksum mismatch: ' + name)
packages = {p.name for p in folder.iterdir() if p.name.endswith(('.apk','.tar.gz','.deb','.exe','.dmg','.zip'))}
select_assets = runpy.run_path(str(Path(__file__).with_name('create-release-draft.py')))['select_assets']
if listed != packages or not required.issubset(listed) or listed != {p.name for p in select_assets(folder, version)}:
    parser.error('Incomplete packages or checksums.')
for name in sorted(listed):
    path = folder / name
    if name.startswith(prefix + 'macos-') and name.endswith('.zip'):
        base = 'CodexBridge.app/Contents/'
        with zipfile.ZipFile(path) as archive:
            members = set()
            for entry in archive.infolist():
                item = Path(entry.filename)
                if (not entry.filename.startswith('CodexBridge.app/') or '..' in item.parts
                        or item in members or item.name in ('kernel_blob.bin', 'GoogleService-Info.plist')):
                    parser.error('Invalid macOS archive entry.')
                members.add(item)
                data = archive.read(entry)
                if (entry.external_attr >> 16) & 0o170000 == 0o120000:
                    target = Path(data.decode())
                    if target.is_absolute() or '..' in target.parts:
                        parser.error('Unsafe macOS framework link.')
                lower = data.lower()
                if any(v in lower or v in entry.filename.lower().encode() for v in values):
                    parser.error('Private data in macOS package.')
                if entry.filename == base + 'MacOS/CodexBridge':
                    if not (entry.external_attr >> 16) & 0o111:
                        parser.error('Missing macOS executable permissions.')
                    if 'universal' in name and (data[:8] != bytes.fromhex('cafebabe00000002') or
                            {struct.unpack_from('>I', data, i)[0] for i in (8, 28)} != {0x01000007, 0x0100000c}):
                        parser.error('Expected an Intel and Apple silicon executable.')
            for needed in ('Info.plist', 'MacOS/CodexBridge', 'Resources/Licenses/LICENSE',
                           'Resources/Licenses/THIRD_PARTY_NOTICES.md', '_CodeSignature/CodeResources'):
                if Path(base + needed) not in members:
                    parser.error('Missing macOS file: ' + needed)
            info = plistlib.loads(archive.read(base + 'Info.plist'))
            if (info.get('CFBundleShortVersionString'), info.get('CFBundleVersion')) != (version, build):
                parser.error('Incorrect macOS version or build number.')
    if name == windows_host:
        with zipfile.ZipFile(path) as archive:
            members = set()
            for item in archive.infolist():
                parts = item.filename.split('/')
                if (len(parts) < 2 or parts[0] != 'codex-bridge' or any(p in ('', '.', '..') for p in parts)
                        or '\\' in item.filename or ':' in item.filename or item.filename.casefold() in members
                        or (item.external_attr >> 16) & 0o170000 != 0o100000):
                    parser.error('Invalid Windows host ZIP member.')
                members.add(item.filename.casefold())
                data = archive.read(item)
                if item.filename == 'codex-bridge/codex-bridge.exe':
                    offset = int.from_bytes(data[60:64], 'little')
                    if (not data.startswith(b'MZ') or data[offset:offset+6] != b'PE\x00\x00\x64\x86'
                            or any(v in data.lower() for v in values)):
                        parser.error('Invalid or private Windows x64 host executable.')
                else:
                    relative = Path(*parts[1:])
                    if not (relative.name == 'LICENSE' or relative.suffix in ('.md', '.txt', '.png')):
                        parser.error('Unexpected file in Windows host ZIP.')
                    scan['check_data'](relative, data, values)
            for needed in ('codex-bridge.exe', 'license', 'readme.md', 'readme.fr.md', 'third_party_notices.md'):
                if 'codex-bridge/' + needed not in members:
                    parser.error('Missing Windows host file: ' + needed)
    if name.endswith('.deb'):
        if name != prefix + 'ubuntu-amd64.deb':
            parser.error('Unexpected Ubuntu package name.')
        def deb_archive(section):
            payload = subprocess.check_output(['ar', 'p', str(path), section + '.tar.gz'])
            return tarfile.open(fileobj=io.BytesIO(payload), mode='r:gz')
        with deb_archive('control') as archive:
            fields = archive.extractfile('./control').read().decode().splitlines()
            if not {'Package: codex-bridge-app', 'Version: ' + version + '-' + build, 'Architecture: amd64'} <= set(fields):
                parser.error('Incorrect Ubuntu package metadata.')
        with deb_archive('data') as archive:
            files = set()
            for entry in archive:
                item = Path(entry.name)
                if (item.is_absolute() or '..' in item.parts or entry.uid or entry.gid
                        or not (entry.isfile() or entry.isdir())):
                    parser.error('Unexpected entry in Ubuntu package.')
                if entry.isdir():
                    continue
                data = archive.extractfile(entry).read()
                if any(v in data.lower() or v in entry.name.lower().encode() for v in values):
                    parser.error('Private data in Ubuntu package.')
                if entry.mode & 0o111:
                    files.add(item.as_posix())
            if not {'opt/codex-bridge-app/codex_bridge', 'usr/bin/codex-bridge-app'} <= files:
                parser.error('Missing Ubuntu client or launcher.')
    if name.endswith('.tar.gz'):
        source = name == prefix + 'source.tar.gz'
        base = 'codex-bridge' if source else 'codex-bridge-' + version
        with tarfile.open(path) as archive:
            members = set()
            for entry in archive:
                item = Path(entry.name)
                test_link = (source and entry.issym() and item.parts[:1] == (base,)
                             and scan['test_link'](item.relative_to(base), entry.linkname)
                             and Path(base, 'backend', item.name) in members)
                if (not item.parts or item.parts[0] != base or '..' in item.parts or item in members
                        or not (entry.isfile() or entry.isdir() or test_link) or entry.uid or entry.gid or entry.uname or entry.gname):
                    parser.error('Unsafe archive entry in ' + name)
                members.add(item)
                if entry.isdir() or test_link:
                    continue
                relative = item.relative_to(base)
                if source and not scan['included'](relative):
                    parser.error('Unexpected source file: ' + str(relative))
                data = archive.extractfile(entry).read()
                if item.name == 'codex-mobile-bridge':
                    if not entry.mode & 0o111 or any(v in data.lower() for v in values):
                        parser.error('Unusable or private host executable: ' + name)
                else:
                    scan['check_data'](relative, data, values)
            for needed in ['LICENSE', 'README.md', 'README.fr.md', 'codex-bridge', 'scripts/install.sh', 'docs/USAGE.md', 'docs/USAGE.fr.md']:
                if Path(base, needed) not in members:
                    parser.error('Missing ' + needed + ' in ' + name)
            if not source and sum(p.name == 'codex-mobile-bridge' for p in members) != 1:
                parser.error('Missing host executable in ' + name)
apks = [folder / (prefix + 'android.apk')]
with zipfile.ZipFile(apks[0]) as apk:
    for entry in apk.namelist():
        data = apk.read(entry).lower()
        if any(value in data for value in values) or entry.endswith(('google-services.json','firebase-service-account.json')):
            parser.error('Personal data or Firebase configuration in APK entry: ' + entry)
signer=shutil.which('apksigner')
if not signer:
    roots=[os.getenv('ANDROID_HOME'),os.getenv('ANDROID_SDK_ROOT'),str(Path.home()/'Library/Android/sdk')]
    candidates=[p for root in roots if root for p in Path(root).glob('build-tools/*/apksigner')]
    signer=str(sorted(candidates)[-1]) if candidates else None
if not signer:parser.error('Android SDK apksigner is required for verification.')
aapt = Path(signer).resolve().with_name('aapt')
badging = subprocess.check_output([aapt if aapt.is_file() else 'aapt', 'dump', 'badging', apks[0]], text=True)
if (not badging.startswith(f"package: name='dev.codexbridge.codex_bridge' versionCode='{build}' versionName='{version}'")
        or 'application-debuggable' in badging):
    parser.error('Wrong Android package, version, build number or debug mode.')
result=subprocess.run([signer,'verify','--verbose','--print-certs',str(apks[0])],capture_output=True,text=True,check=True)
if 'Android Debug' in result.stdout:parser.error('Debug-signed APK rejected.')
print('Checksums, corresponding source and non-debug APK signature verified.')
