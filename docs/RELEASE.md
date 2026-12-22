# macOS development release

Run from the repository root. Install both macOS Rust targets and Flutter dependencies as described in [README](../README.md). The Release target uses the sandbox with user-selected read/write access and app-scoped bookmarks. The local signature is ad hoc.

```sh
tool/dmg.sh
ECHO_TEST_INTEL=1 ECHO_BENCH=1 tool/verify_macos.sh
```

The first command aborts if the versioned image exists. The second is independently repeatable and mounts the image read-only. It checks the version, signature, executable and framework slices, API symbols and packaged engine. The two environment variables optionally enable translated Intel checks with a compatible system Python, and generated image and folder benchmarks. Leave them unset for routine verification. The smoke test only copies generated files. It never executes a recycling plan.

If strict verification reports a modified nested framework after incremental Flutter compilation, stop packaging. With the development app closed, move only the generated Release/Echo.app aside in an ignored directory and rebuild a fresh bundle. Keep all prior DMGs. Do not bypass signature validation. Check the packaged frameworks even when the build succeeds.

## Distribution remains pending

The [example settings](../tool/DeveloperID.xcconfig.example) are inert and contain no credentials. For an authorized distribution build, apply them to the Runner Release configuration in a separate local configuration with the correct team and certificate. Audit sandbox entitlements and every embedded binary. Confirm the Developer ID identity, hardened runtime, secure timestamp and absence of debugging privileges. Test both architectures on clean Macs and exercise folder authorization and native recycling with explicitly authorized generated data.

Follow [Apple’s notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) after separate authorization for any upload. Sign the final disk image, submit with notarytool, inspect the result, and staple and validate the accepted ticket. Test Gatekeeper from a fresh download. The local scripts do not submit, publish, purchase certificates or access distribution credentials.
