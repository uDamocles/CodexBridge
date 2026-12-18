#!/usr/bin/env python3
import base64,os,shutil,subprocess
from pathlib import Path
root=Path(__file__).resolve().parent.parent
encoded=os.environ.get('CODEX_BRIDGE_ANDROID_KEYSTORE_BASE64')
if not encoded:raise SystemExit('ANDROID_KEYSTORE_BASE64 is required. CI never generates replacement signing keys.')
key=Path(os.environ['RUNNER_TEMP'])/'codex-bridge-release.p12'
key.write_bytes(base64.b64decode(encoded,validate=True));key.chmod(0o600)
environment=os.environ.copy();environment.update(CODEX_BRIDGE_ANDROID_KEYSTORE=str(key),CODEX_BRIDGE_PUBLIC_RELEASE='true',CODEX_BRIDGE_WITHOUT_FIREBASE='true')
try:
 subprocess.run(['bash','scripts/build-android.sh','--release','--no-pub'],cwd=root,env=environment,check=True)
 version=subprocess.check_output(['python3','scripts/release-version.py'],cwd=root,text=True).strip()
 dest=root/f'dist/public-assets/codex-bridge-{version}-android.apk';dest.parent.mkdir(parents=True,exist_ok=True)
 shutil.copy2(root/'frontend/build/app/outputs/flutter-apk/app-release.apk',dest)
finally:key.unlink(missing_ok=True)
