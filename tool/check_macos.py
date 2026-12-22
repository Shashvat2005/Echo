"""Check the release bundle itself, including Xcode-injected entitlements."""
import plistlib
from pathlib import Path
import subprocess
import sys


app, version = sys.argv[1:]
info = plistlib.loads((Path(app) / 'Contents/Info.plist').read_bytes())
if info['CFBundleShortVersionString'] != version:
    raise SystemExit('Version mismatch between pubspec and app')
build = next(line.split('+')[1].strip() for line in Path('pubspec.yaml').read_text().splitlines()
             if line.startswith('version: '))
if info['CFBundleVersion'] != build:
    raise SystemExit('Build mismatch between pubspec and app')
print(f"Echo {version} ({build}) for macOS {info['LSMinimumSystemVersion']} or later")
required = plistlib.loads(Path('macos/Runner/Release.entitlements').read_bytes())
for arch in ['arm64', 'x86_64']:
    xml = subprocess.check_output(['codesign', '-d', '--arch', arch,
                                   '--entitlements', '-', '--xml', app])
    values = plistlib.loads(xml)
    if values.get('com.apple.security.get-task-allow'):
        raise SystemExit(f'Release allows debugger attachment on {arch}')
    if not values.get('com.apple.security.app-sandbox') or any(
            values.get(key) != value for key, value in required.items()):
        raise SystemExit(f'Missing release entitlement on {arch}')
    print(f'{arch} sandbox and release entitlements verified')
