#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
flutter build macos --release
app=build/macos/Build/Products/Release/Echo.app
codesign --verify --strict --deep "$app"
for binary in MacOS/Echo Frameworks/echo_core.framework/echo_core Frameworks/App.framework/App Frameworks/FlutterMacOS.framework/FlutterMacOS; do
    tool/darwin/lipo "$app/Contents/$binary" -verify_arch arm64 x86_64
done
mkdir -p build/dist
out="build/dist/Echo-0.2.0.dmg"
if [ -e "$out" ]; then echo "Image already exists: $out" >&2; exit 1; fi
hdiutil create -volname Echo -srcfolder "$app" -format UDZO "$out"
hdiutil verify "$out"
