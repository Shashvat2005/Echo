#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
version=$(awk -F'[ +]' '/^version: /{print $2; exit}' pubspec.yaml)
test -n "$version"
release=$(awk '/^version: /{print $2; exit}' pubspec.yaml)
out="build/dist/Echo-$release.dmg"
if [ -e "$out" ]; then echo "Image already exists: $out" >&2; exit 1; fi
flutter build macos --release -t lib/main.dart
app=build/macos/Build/Products/Release/Echo.app
codesign --verify --strict --deep "$app"
python3 tool/check_macos.py "$app" "$version"
for binary in MacOS/Echo Frameworks/objective_c.framework/objective_c Frameworks/echo_core.framework/echo_core Frameworks/App.framework/App Frameworks/FlutterMacOS.framework/FlutterMacOS; do
    tool/darwin/lipo "$app/Contents/$binary" -verify_arch arm64 x86_64
done
python3 tool/smoke.py "$app/Contents/Frameworks/echo_core.framework/echo_core"
mkdir -p build/dist
hdiutil create -volname Echo -srcfolder "$app" -format UDZO "$out"
hdiutil verify "$out"
