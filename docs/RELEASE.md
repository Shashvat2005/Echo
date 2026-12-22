# macOS development release

Run from the repository root. Install both macOS Rust targets and Flutter dependencies as described in [README](../README.md). The Release target uses the sandbox with user-selected read/write access and app-scoped bookmarks. The local signature is ad hoc.

```sh
tool/dmg.sh
ECHO_TEST_INTEL=1 ECHO_BENCH=1 tool/verify_macos.sh
```

The scripts use the full version and build number in pubspec.yaml. The current image is `build/dist/Echo-0.4.0+7.dmg`. Packaging aborts if this file exists. The verification command is independently repeatable and mounts the image read-only. It checks the version, signature, executable and framework slices, API symbols and packaged engine. The two environment variables optionally enable translated Intel checks with a compatible system Python, and generated image and folder benchmarks. Leave them unset for routine verification. The smoke test only copies generated files. It never executes a recycling plan.

If strict verification reports a modified nested framework after incremental Flutter compilation, stop packaging. With the development app closed, move only the generated Release/Echo.app aside in an ignored directory and rebuild a fresh bundle. Keep all prior DMGs. Do not bypass signature validation. Check the packaged frameworks even when the build succeeds.

## Distribution remains pending

The [example settings](../tool/DeveloperID.xcconfig.example) are inert and contain no credentials. For an authorized distribution build, apply them to the Runner Release configuration in a separate local configuration with the correct team and certificate. Audit sandbox entitlements and every embedded binary. Confirm the Developer ID identity, hardened runtime, secure timestamp and absence of debugging privileges. Test both architectures on clean Macs and exercise folder authorization and native recycling with explicitly authorized generated data.

Follow [Apple’s notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) after separate authorization for any upload. Sign the final disk image, submit with notarytool, inspect the result, and staple and validate the accepted ticket. Test Gatekeeper from a fresh download. The local scripts do not submit, publish, purchase certificates or access distribution credentials.

## 0.4.0 Vault checks

Both packaged slices now exercise a generated project with retained sensitive data, verified Dart exclusions, Unicode names and a safe restore. The following additional probes use a locally built release core. The builds script requires the named offline SDKs and runs only its own generated examples. The volume probe creates and ejects a new APFS sparse image. It leaves the temporary image available for inspection. The two opt-in live bin probes are omitted here. Neither is required to verify a package.

```sh
export PYTHONDONTWRITEBYTECODE=1
core=build/macos/Build/Products/Release/Echo.app/Contents/Frameworks/echo_core.framework/echo_core
python3 tool/folder_exhaustive.py "$core"
python3 tool/image_bench.py "$core"
python3 tool/vault_detection.py "$core"
python3 tool/vault_safety.py "$core"
python3 tool/vault_roundtrip.py "$core"
python3 tool/vault_builds.py "$core"
python3 tool/vault_volume.py "$core"
/usr/bin/time -l python3 tool/vault_bench.py "$core"
```

The optional `--zip64` benchmark needs at least 10 GiB of free temporary storage. The crash probe exits its generated writer subprocess while a ZIP is in flight. It never terminates an interactive Echo instance.
