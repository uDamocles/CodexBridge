#!/usr/bin/env python3
"""Create a persistent publication key outside the source tree. Never prints secrets."""
import argparse
import os
import secrets
import shutil
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--directory', type=Path, default=Path.home()/'.config/codex-bridge/release')
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
folder = args.directory.expanduser().resolve()
if folder.is_relative_to(root):
    parser.error('Signing credentials must be stored outside the source tree.')
keytool = shutil.which('keytool')
if not keytool:
    parser.error('Install a JDK providing keytool first.')
keystore = folder/'android-release.p12'
properties = folder/'android-signing.properties'
if keystore.exists() or properties.exists():
    if keystore.is_file() and properties.is_file():
        print('Existing publication key preserved. No credential was changed.')
        raise SystemExit(0)
    parser.error('Incomplete signing directory; preserve it and select another directory.')
folder.mkdir(parents=True, mode=0o700, exist_ok=True)
os.chmod(folder, 0o700)
password = secrets.token_urlsafe(36)
environment = os.environ.copy()
environment['BRIDGE_NEW_KEY_PASSWORD'] = password
previous_umask = os.umask(0o077)
try:
    subprocess.run([keytool, '-genkeypair', '-keystore', str(keystore), '-storetype', 'PKCS12',
                    '-alias', 'codex-bridge-release', '-keyalg', 'RSA', '-keysize', '4096',
                    '-validity', '10000', '-dname', 'CN=Codex Bridge',
                    '-storepass:env', 'BRIDGE_NEW_KEY_PASSWORD', '-keypass:env', 'BRIDGE_NEW_KEY_PASSWORD'],
                   env=environment, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    os.chmod(keystore, 0o600)
    escaped = str(keystore).replace('\\', '\\\\').replace(':', '\\:')
    with properties.open('x') as out:
        out.write(f'storeFile={escaped}\nstorePassword={password}\nkeyAlias=codex-bridge-release\nkeyPassword={password}\n')
    os.chmod(properties, 0o600)
finally:
    os.umask(previous_umask)
print('Private publication key created outside the source tree. Keep an encrypted backup of this directory.')
