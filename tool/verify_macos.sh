#!/bin/bash
# Inspect Echo's own local disk image without writing into the bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(awk -F'[ +]' '/^version: /{print $2; exit}' pubspec.yaml)
test -n "$version"
release=$(awk '/^version: /{print $2; exit}' pubspec.yaml)
image="build/dist/Echo-$release.dmg"
hdiutil verify "$image"
mount=$(mktemp -d /private/tmp/Echo-verify.XXXXXXXX)
trap 'rmdir "$mount" 2>/dev/null || true' EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image" >/dev/null
trap 'hdiutil detach "$mount" >/dev/null && rmdir "$mount"' EXIT
app="$mount/Echo.app"
codesign --verify --deep --strict "$app"
python3 tool/check_macos.py "$app" "$version"
for binary in MacOS/Echo Frameworks/{App.framework/App,echo_core.framework/echo_core,FlutterMacOS.framework/FlutterMacOS,objective_c.framework/objective_c}; do
    file="$app/Contents/$binary"
    echo "$binary"
    tool/darwin/lipo "$file" -verify_arch arm64 x86_64
    lipo -archs "$file"
    xcrun vtool -show-build "$file" | grep minos
done
core="$app/Contents/Frameworks/echo_core.framework/echo_core"
for cpu in arm64 x86_64; do
    symbols=$(nm -arch "$cpu" -gU "$core")
    for name in echo_call echo_free; do
        grep " _${name}$" <<<"$symbols"
    done
done
export PYTHONDONTWRITEBYTECODE=1
python3 tool/smoke.py "$core"
if [[ ${ECHO_TEST_INTEL:-0} == 1 ]]; then
    arch -x86_64 /usr/bin/python3 tool/smoke.py "$core"
fi
if [[ ${ECHO_BENCH:-0} == 1 ]]; then
    python3 tool/image_bench.py "$core"
    /usr/bin/time -l python3 tool/folder_bench.py "$core"
fi
shasum -a 256 "$image"
