#!/usr/bin/env python3
"""Build public APKs from a sanitized, neutral temporary checkout."""
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

root=Path(__file__).resolve().parent.parent
arguments=sys.argv[1:]
if any(x in arguments for x in ['--debug','--profile','--split-per-abi']):
    raise SystemExit('Public packaging requires a universal release APK.')
if any(x.startswith('--dart-define') for x in arguments):
    raise SystemExit('Public packaging does not accept private Dart build defines.')
flutter=os.environ.get('CODEX_BRIDGE_FLUTTER_BIN','flutter')
with tempfile.TemporaryDirectory(prefix='bridge-public-build-',dir='/tmp') as folder:
    stage=Path(folder)
    archive=stage/'source.tar.gz'
    subprocess.run([sys.executable,str(root/'scripts/export-source.py'),str(archive)],check=True)
    with tarfile.open(archive) as source:
        files = []
        for entry in source:
            path=Path(entry.name)
            if entry.issym() and path.parent == Path("codex-bridge/backend/test"):
                continue  # Android builds never need Go test links.
            if not entry.isfile() or path.is_absolute() or '..' in path.parts:
                raise SystemExit('Unsafe source archive entry.')
            files.append(entry)
        source.extractall(stage, members=files)
    checkout=stage/'codex-bridge'
    pub=[flutter,'pub','get','--enforce-lockfile']
    if os.environ.get('CODEX_BRIDGE_PUB_OFFLINE')=='true':pub.append('--offline')
    subprocess.run(pub,cwd=checkout/'frontend',check=True)
    environment=os.environ.copy()
    environment.update(CODEX_BRIDGE_PUBLIC_STAGED='true',CODEX_BRIDGE_PUBLIC_RELEASE='true',CODEX_BRIDGE_WITHOUT_FIREBASE='true')
    subprocess.run(['bash','scripts/build-android.sh',*arguments],cwd=checkout,env=environment,check=True)
    apk=checkout/'frontend/build/app/outputs/flutter-apk/app-release.apk'
    destination=root/'frontend/build/app/outputs/flutter-apk/app-release.apk'
    destination.parent.mkdir(parents=True,exist_ok=True)
    shutil.copy2(apk,destination)
print('Public APK built from sanitized sources in a neutral build directory.')
