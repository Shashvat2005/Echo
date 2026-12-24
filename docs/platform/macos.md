# Echo for macOS

Echo finds duplicate files, compares folders, and archives development projects locally. Review paths and proposed actions before making changes. This development build is for evaluation with generated copies. The complete sandboxed cleanup workflow still needs manual verification.

[Source and documentation](https://github.com/Shashvat2005/Echo/tree/main) · [Windows](https://github.com/Shashvat2005/Echo/tree/windows) · [Project Vault guide](https://github.com/Shashvat2005/Echo/blob/main/PROJECT_VAULT.md)

![Echo review screen rendered with synthetic data](https://raw.githubusercontent.com/Shashvat2005/Echo/main/docs/screens/after/light/review.png)

## Downloads

| Platform | Installer | SHA-256 |
| --- | --- | --- |
| macOS universal | [Echo 0.4.0+7 DMG](https://github.com/Shashvat2005/Echo/releases/download/v0.4.0-build.7/Echo-0.4.0%2B7-macOS-Universal.dmg) | [Checksum file](https://github.com/Shashvat2005/Echo/releases/download/v0.4.0-build.7/SHA256SUMS.txt) |
| Windows x64 | [Echo 0.4.1+8 Setup](https://github.com/Shashvat2005/Echo/releases/download/v0.4.1-build.8/Echo-0.4.1%2B8-Windows-x64-Setup.exe) | [Checksum file](https://github.com/Shashvat2005/Echo/releases/download/v0.4.1-build.8/SHA256SUMS.txt) |

[Windows scan diagnostics](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.1-build.8) · [Build 7 for macOS and Windows](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.0-build.7)

## Installation

Verify the checksum, open the DMG, drag Echo to Applications and eject the disk image. Launch Echo from Applications. If Gatekeeper blocks it, build from reviewed source or wait for a notarized release. Keep macOS security controls enabled.

## Requirements and access

macOS 13 or later is required. The universal build contains Apple silicon and Intel slices. The engine has been checked on Apple silicon and under Intel translation. Physical Intel testing remains open.

Choose folders through the system picker and grant the requested access. Finder and macOS privacy permissions can affect which locations are accessible. A saved read-only bookmark is optional, and macOS may require a folder to be selected again. Removable and network volumes can disconnect or change permissions. Reconnect and reselect them, then review a fresh preview. Physical external and network storage testing remains open.

## Workflows and recovery

Echo separates exact duplicate cleanup from similarity suggestions. Confirm a reviewed selection before eligible duplicates move to native Trash. History can recreate contents from a verified surviving copy for supported recent operations. Use Trash to recover original metadata or older operations. Native Trash has been tested with generated data, but the full interactive sandboxed workflow remains unverified.

Project Vault inventories development projects and creates verified ZIP archives. The default keeps the original. Review exclusions and retain an independent backup. ZIPs are unencrypted and do not preserve all filesystem metadata. Some source layouts or metadata prevent recycling. [See the Vault screenshots](https://github.com/Shashvat2005/Echo/tree/main/docs/screens/vault).

## Build and verify

Install Flutter 3.44.6, Rust 1.100.1, Xcode and both Rust targets, then run the following commands.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
flutter pub get
flutter run -d macos
```

For a universal development disk image, run `tool/dmg.sh`. Verify an existing image with `tool/verify_macos.sh`. Translated Intel checks can be enabled with `ECHO_TEST_INTEL=1`. See [building](https://github.com/Shashvat2005/Echo/blob/main/BUILDING.md) and [macOS release verification](https://github.com/Shashvat2005/Echo/blob/main/docs/RELEASE.md) for prerequisites and limits.

## Tests

Use generated fixtures. Run `cargo test --locked --manifest-path native/Cargo.toml`, `flutter analyze --no-pub` and `flutter test --no-pub`. Leave the live recycling test disabled.

## Troubleshooting

If a location cannot be opened, check macOS privacy permissions and select it again. If a drive disappears, reconnect it and create a fresh preview. If a package fails signature verification, rebuild a fresh bundle and follow the release guide. Do not bypass verification. Interrupted operations are recorded in History and are not automatically replayed. Check both source and destination before retrying.
