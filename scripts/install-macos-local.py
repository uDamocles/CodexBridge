#!/usr/bin/env python3
"""Install Codex Bridge locally, retaining the current local build mode."""
import argparse,os,plistlib,shutil,subprocess,tempfile,time,platform,hashlib
from pathlib import Path
root=Path(__file__).resolve().parent.parent
parser=argparse.ArgumentParser(description=__doc__)
mode=parser.add_mutually_exclusive_group()
mode.add_argument('--release',dest='release',action='store_true',default=None,help='Build and install an optimized macOS application')
mode.add_argument('--debug',dest='release',action='store_false',help='Use the debug runner and refresh the Flutter assets')
parser.add_argument('--skip-assemble',action='store_true',help='Use the existing local Flutter framework output')
parser.add_argument('--verify-only',action='store_true',help='Verify the installed local client and its private profile')
parser.add_argument('--launch',action='store_true',help='Open the installed app and verify its running Flutter code')
args=parser.parse_args()
if platform.system()!='Darwin':parser.error('This installer requires macOS.')
base=Path('/Applications') if os.access('/Applications',os.W_OK) else Path.home()/'Applications'
base.mkdir(parents=True,exist_ok=True)
target=base/'CodexBridge.app'

release=args.release
if release is None:
 installed=target/'Contents/Info.plist'
 release=installed.is_file() and plistlib.loads(installed.read_bytes()).get('CodexBridgeLocalRelease',False)
mode_name='Release' if release else 'Debug'
source=root/'frontend/build/macos/Build/Products'/mode_name/'CodexBridge.app'
frameworks=root/'frontend/build/macos-local-install-frameworks'
assets=Path('App.framework/Resources/flutter_assets/kernel_blob.bin')
code=Path('App.framework/Versions/A/App') if release else assets
if not args.skip_assemble and not args.verify_only:
 flutter=os.environ.get('CODEX_BRIDGE_FLUTTER_BIN') or shutil.which('flutter')
 if not flutter:
  candidate=Path.home()/'dev/flutter/bin/flutter'
  if candidate.is_file():flutter=str(candidate)
 if not flutter:parser.error('Flutter is required; set CODEX_BRIDGE_FLUTTER_BIN.')
 if release:
  subprocess.run([flutter,'build','macos','--release','--dart-define=CODEX_BRIDGE_LOCAL_RELAUNCH=true'],cwd=root/'frontend',check=True)
 else:
  subprocess.run([flutter,'assemble','-dTargetPlatform=darwin','-dBuildMode=debug','-dTargetFile=lib/main.dart','-dDarwinArchs='+platform.machine(),'--output='+str(frameworks),'debug_macos_bundle_flutter_assets'],cwd=root/'frontend',check=True)
if not args.verify_only:
 if not source.is_dir():parser.error('The native macOS runner is missing. Build it before installing.')
 if release:
  frameworks=source/'Contents/Frameworks'
  if (frameworks/assets).exists():parser.error('Unexpected debug assets in the release build.')
 if not (frameworks/code).is_file():parser.error('The compiled Flutter application is missing.')
 if not release and not (frameworks/'native_assets/bridge_image_panel.framework/bridge_image_panel').is_file():parser.error('The macOS image panel is missing. Assemble the current Flutter assets before installation.')

def app_processes(executable):
 lines=subprocess.check_output(['/bin/ps','-axo','pid=,comm='],text=True).splitlines()
 return [fields[0] for line in lines if len(fields:=line.split(None,1))==2 and fields[1]==str(executable)]

def launch_and_verify():
 # Launch Services may return success for a window still mapped to the backup.
 native=target/'Contents/Resources/Native.app/Contents'
 loaded_code=(native/'Frameworks'/code).resolve(strict=True)
 def running():
  for pid in app_processes(native/'MacOS/CodexBridge'):
   files=subprocess.run(['/usr/sbin/lsof','-nP','-a','-p',pid,'-d','txt','-Fn'],capture_output=True,text=True)
   if 'n'+str(loaded_code) in files.stdout.splitlines():
    print('Running installed Flutter application, PID',pid)
    return True
  return False
 if running():return
 launcher=target/'Contents/MacOS/CodexBridge'
 direct=None
 if not app_processes(launcher) and subprocess.run(['/usr/bin/open','-n',str(target)]).returncode:
  direct=subprocess.Popen([str(launcher)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,start_new_session=True)
 for _ in range(40):
  time.sleep(.5)
  if running():return
  if direct and direct.poll() not in (None,0):
   raise SystemExit('macOS could not start the installed app in this session. Existing windows were left intact.')
 raise SystemExit('Installed app did not start within 20 seconds. Existing windows were left intact.')

if args.verify_only:
 subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict',str(target)],check=True)
 subprocess.run([str(target/'Contents/MacOS/CodexBridge'),'--check'],check=True)
 print('Verified installed local application:',target)
 if args.launch:launch_and_verify()
 raise SystemExit(0)
stage=Path(tempfile.mkdtemp(prefix='.bridge-install-',dir=base))/'CodexBridge.app'
resources=stage/'Contents/Resources';macos=stage/'Contents/MacOS'
resources.mkdir(parents=True);macos.mkdir()
native=resources/'Native.app';shutil.copytree(source,native,symlinks=True)
if not release:
 for name in ['App.framework','FlutterMacOS.framework']:
  dest=native/'Contents/Frameworks'/name
  if dest.exists():shutil.rmtree(dest)
  shutil.copytree(frameworks/name,dest,symlinks=True)
 for asset in (frameworks/'native_assets').iterdir():
  dest=native/'Contents/Frameworks'/asset.name
  if dest.exists():shutil.rmtree(dest)
  shutil.copytree(asset,dest,symlinks=True)
info=plistlib.loads((native/'Contents/Info.plist').read_bytes())
# The cached runner may predate the current privacy descriptions.
source_info=plistlib.loads((root/'frontend/macos/Runner/Info.plist').read_bytes())
for key in ('NSCameraUsageDescription','NSLocalNetworkUsageDescription'):
 info[key]=source_info[key]
(native/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
info.update(CodexBridgeLocalRelease=release,CFBundleExecutable='CodexBridge',CFBundleIdentifier='dev.codexbridge.local-launcher',CFBundleDisplayName='Codex Bridge',CFBundleName='Codex Bridge',LSUIElement=True)
(stage/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
for icon in (native/'Contents/Resources').glob('*.icns'):shutil.copy2(icon,resources/icon.name)
developer=Path(subprocess.check_output(['/usr/bin/xcode-select','-p'],text=True).strip())
clang=developer/'Toolchains/XcodeDefault.xctoolchain/usr/bin/clang'
sdk=developer/'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'
subprocess.run([str(clang),'-Os','-fobjc-arc','-framework','AppKit','-isysroot',str(sdk),'-arch',platform.machine(),'-mmacosx-version-min=12.0',str(root/'packaging/macos/local_launcher.m'),'-o',str(macos/'CodexBridge')],check=True)
# Re-sign dependencies from the inside out. Vendor requirements cannot be
# preserved when replacing a Developer ID signature with local ad-hoc signing.
magic={b'\xcf\xfa\xed\xfe',b'\xce\xfa\xed\xfe',b'\xca\xfe\xba\xbe',b'\xca\xfe\xba\xbf'}
for path in sorted(native.rglob('*'),key=lambda p:len(p.parts),reverse=True):
 if path.is_file() and not path.is_symlink():
  with path.open('rb') as f:header=f.read(4)
  if header in magic:
   subprocess.run(['/usr/bin/codesign','--force','--sign','-','--preserve-metadata=entitlements,flags,identifier',str(path)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
for framework in sorted(native.rglob('*.framework'),key=lambda p:len(p.parts),reverse=True):
 if framework.is_dir() and not framework.is_symlink():
  subprocess.run(['/usr/bin/codesign','--force','--sign','-','--preserve-metadata=entitlements,flags,identifier',str(framework)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
for bundle in [native,stage]:
 options=['--entitlements',str(root/'frontend/macos/Runner'/('Release.entitlements' if release else 'DebugProfile.entitlements'))] if bundle==native else []
 subprocess.run(['/usr/bin/codesign','--force','--sign','-','--preserve-metadata=flags,identifier',*options,str(bundle)],check=True)
 subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict',str(bundle)],check=True)
subprocess.run([str(macos/'CodexBridge'),'--check'],check=True)
if not release:
 expected=hashlib.sha256((frameworks/code).read_bytes()).digest()
 assert hashlib.sha256((native/'Contents/Frameworks'/code).read_bytes()).digest()==expected
if target.exists():
 backup=base/('.CodexBridge.before-install-'+time.strftime('%Y%m%d-%H%M%S')+'.app')
 assert not backup.exists();os.rename(target,backup);print('Previous application preserved:',backup)
try:os.rename(stage,target)
except OSError:
 if 'backup' in locals() and backup.exists() and not target.exists():os.rename(backup,target)
 raise
stage.parent.rmdir()
print('Installed local macOS',mode_name,'version:',target)
print('Ad-hoc signatures, private profile and current Flutter code verified.')
if args.launch:launch_and_verify()
