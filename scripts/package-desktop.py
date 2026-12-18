#!/usr/bin/env python3
"""Package native Flutter builds. Publisher certificates are optional."""
import argparse
import os
import platform
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION, BUILD = re.search(r'^version:\s*([^+\s]+)\+(\d+)$', (ROOT/'frontend/pubspec.yaml').read_text(), re.M).groups()
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('platform', choices=['linux','macos'])
parser.add_argument('--output', type=Path, default=ROOT/'dist/desktop')
parser.add_argument('--universal', action='store_true', help='Require both Mac architectures in every executable')
args = parser.parse_args()
if args.universal and args.platform != 'macos':
    parser.error('--universal requires macos')
output = args.output.resolve()
output.mkdir(parents=True, exist_ok=True)
arch = 'arm64' if platform.machine().lower() in ['arm64','aarch64'] else 'amd64'

def run(command):
    subprocess.run([str(x) for x in command], check=True)

def licenses(destination):
    destination.mkdir(parents=True, exist_ok=True)
    for source,name in [('LICENSE','LICENSE'),('frontend/THIRD_PARTY_NOTICES.md','THIRD_PARTY_NOTICES.md'),('frontend/assets/fonts/OFL.txt','OFL.txt'),('docs/readme-viewer/markdown-LICENSE.txt','markdown-LICENSE.txt')]:
        shutil.copy2(ROOT/source,destination/name)

with tempfile.TemporaryDirectory(prefix='bridge-desktop-') as temporary:
    stage = Path(temporary)
    if args.platform == 'linux':
        if platform.system() != 'Linux': parser.error('Linux packaging must run on a Linux build host.')
        flutter_arch = 'arm64' if arch=='arm64' else 'x64'
        bundle = ROOT/f'frontend/build/linux/{flutter_arch}/release/bundle'
        if not (bundle/'codex_bridge').is_file(): parser.error('Run flutter build linux --release first.')
        app = stage/'opt/codex-bridge-app'
        shutil.copytree(bundle,app)
        executable = stage/'usr/bin/codex-bridge-app'
        executable.parent.mkdir(parents=True)
        executable.write_text('#!/bin/sh\nexec /opt/codex-bridge-app/codex_bridge "$@"\n')
        executable.chmod(0o755)
        desktop = stage/'usr/share/applications/dev.codexbridge.codex_bridge.desktop'
        desktop.parent.mkdir(parents=True)
        desktop.write_text('[Desktop Entry]\nType=Application\nName=Codex Bridge\nComment=Monitor and control your Codex conversations\nExec=codex-bridge-app\nIcon=codex-bridge-app\nTerminal=false\nCategories=Development;\nStartupWMClass=dev.codexbridge.codex_bridge\n')
        icon = stage/'usr/share/icons/hicolor/256x256/apps/codex-bridge-app.png'
        icon.parent.mkdir(parents=True)
        shutil.copy2(ROOT/'frontend/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png',icon)
        licenses(stage/'usr/share/doc/codex-bridge-app')
        control = stage/'DEBIAN/control'
        control.parent.mkdir()
        size = sum(p.stat().st_size for p in stage.rglob('*') if p.is_file())//1024+1
        control.write_text(f'Package: codex-bridge-app\nVersion: {VERSION}-{BUILD}\nArchitecture: {arch}\nMaintainer: Codex Bridge\nSection: devel\nPriority: optional\nInstalled-Size: {size}\nDepends: libc6 (>= 2.39), libstdc++6, libgtk-3-0t64 | libgtk-3-0, libsecret-1-0, gnome-keyring, libjsoncpp25, libegl1, libgles2, libegl-mesa0, libgl1, libgl1-mesa-dri\nDescription: Codex Bridge desktop client\n Monitor and control Codex conversations through your private Bridge.\n Linux approvals use the native Codex terminal or the original session.\n')
        destination = output/f'codex-bridge-{VERSION}-ubuntu-{arch}.deb'
        if destination.exists(): parser.error('Output exists; preserve it or choose another output directory.')
        # The release verifier can also inspect gzip archives on macOS.
        run(['dpkg-deb','-Zgzip','--root-owner-group','--build',stage,destination])
    else:
        if platform.system() != 'Darwin': parser.error('macOS packaging must run on a macOS build host.')
        source = ROOT/'frontend/build/macos/Build/Products/Release/CodexBridge.app'
        if not source.is_dir(): parser.error('Run flutter build macos --release first.')
        app = stage/'CodexBridge.app'
        run(['ditto',source,app])
        # Xcode can keep absolute Swift package paths in the debug symbol table.
        # Strip only the staged copy before signing it again.
        run(['strip', '-S', app/'Contents/MacOS/CodexBridge'])
        licenses(app/'Contents/Resources/Licenses')
        licenses(stage/'Licenses')
        label = 'arm64' if arch=='arm64' else 'intel'
        if args.universal:
            for path in app.rglob('*'):
                if path.is_file() and not path.is_symlink() and os.access(path, os.X_OK):
                    architectures = subprocess.check_output(['lipo', '-archs', path], text=True).split()
                    if not {'arm64', 'x86_64'}.issubset(architectures):
                        parser.error(f'Missing universal binary: {path.name}')
            label = 'universal'
        identity = os.getenv('CODEX_BRIDGE_MAC_SIGN_IDENTITY')
        profile = os.getenv('CODEX_BRIDGE_MAC_NOTARY_PROFILE')
        if not identity or not profile:
            destination = output/f'codex-bridge-{VERSION}-macos-{label}-unsigned.zip'
            if destination.exists(): parser.error('Output exists; choose another output directory.')
            # Adding the license files invalidates the previous bundle signature.
            # Keep the local code signature for macOS without claiming a verified publisher.
            for framework in (app/'Contents/Frameworks').glob('*.framework'):
                run(['codesign','--force','--sign','-',framework])
            run(['codesign','--force','--sign','-','--entitlements',ROOT/'frontend/macos/Runner/Release.entitlements',app])
            run(['codesign','--verify','--deep','--strict',app])
            run(['ditto','-c','-k','--norsrc','--noextattr','--keepParent',app,destination])
            print('macOS ZIP with ad-hoc signature, no Developer ID or notarization.')
        else:
            # Sign nested Mach-O code before signing the application bundle.
            magics={b'\xcf\xfa\xed\xfe',b'\xfe\xed\xfa\xcf',b'\xca\xfe\xba\xbe',b'\xbe\xba\xfe\xca'}
            for path in sorted(app.rglob('*'),key=lambda p:len(p.parts),reverse=True):
                if path.is_file() and not path.is_symlink():
                    with path.open('rb') as f: magic=f.read(4)
                    if magic in magics:run(['codesign','--force','--options','runtime','--timestamp','--sign',identity,path])
                elif path.is_dir() and path.suffix=='.framework':
                    run(['codesign','--force','--options','runtime','--timestamp','--sign',identity,path])
            run(['codesign','--force','--options','runtime','--timestamp','--sign',identity,'--entitlements',ROOT/'frontend/macos/Runner/Release.entitlements',app])
            run(['codesign','--verify','--deep','--strict',app])
            (stage/'Applications').symlink_to('/Applications')
            destination = output/f'codex-bridge-{VERSION}-macos-{label}.dmg'
            if destination.exists():parser.error('Output exists; choose another output directory.')
            run(['hdiutil','create','-volname','Codex Bridge','-srcfolder',stage,'-format','UDZO',destination])
            run(['xcrun','notarytool','submit',destination,'--keychain-profile',profile,*(['--keychain',os.environ['CODEX_BRIDGE_MAC_KEYCHAIN']] if os.getenv('CODEX_BRIDGE_MAC_KEYCHAIN') else []),'--wait'])
            run(['xcrun','stapler','staple',destination])
            run(['xcrun','stapler','validate',destination])
    print(destination.name)
