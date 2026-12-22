# Echo for Windows

Echo finds duplicate files, compares folders, and archives development projects locally. The Windows implementation targets Windows 10 and 11 x64, but has not yet been linked or run on Windows. Treat it as development source pending native verification.

[Source and documentation](https://github.com/Shashvat2005/Echo/tree/main) · [macOS](https://github.com/Shashvat2005/Echo/tree/macos) · [Project Vault guide](https://github.com/Shashvat2005/Echo/blob/main/PROJECT_VAULT.md)

![Echo review screen rendered with synthetic data on macOS](https://raw.githubusercontent.com/Shashvat2005/Echo/main/docs/screens/after/light/review.png)

<!-- downloads:start -->
## Download

The Echo 0.4.0+7 Windows installer is pending. The intended installer name is `Echo-0.4.0+7-Windows-x64-Setup.exe`. Windows SmartScreen may warn about an unsigned or unfamiliar installer. Signing and native installation checks remain pending.
<!-- downloads:end -->

## Installation

Once available, compare the installer hash with the release checksum. Run Setup, choose a per-user directory and optionally add a desktop shortcut. Use Windows Installed apps to uninstall. Confirm the source before trusting an unsigned package. Keep SmartScreen enabled.

## Access and recovery

Folder access depends on Windows permissions and the availability of each drive. Reconnect removable drives and review a fresh preview if a location changes. Native Windows behavior, including removable and network volumes, remains to be tested.

Eligible duplicate cleanup is designed to use the Recycle Bin after review and confirmation. The Windows adapter and its recovery behavior have not yet passed native runtime checks. History supports verified-copy recovery for eligible recent operations. The Recycle Bin is needed for original metadata and older operations. Check source and destination before retrying an interrupted operation.

Project Vault inventories development projects and creates verified ZIP archives while keeping originals by default. Review exclusions and retain an independent backup. ZIPs are unencrypted and do not preserve all filesystem metadata. Original-project recycling is withheld when metadata cannot be established. Windows Vault behavior still needs native testing. [See the Vault screenshots](https://github.com/Shashvat2005/Echo/tree/main/docs/screens/vault).

## Build and verify

Install Flutter 3.44.6, Rust 1.100.1 with the MSVC target, Visual Studio with Desktop development with C++, and Inno Setup 6. From PowerShell at the repository root, run the following commands.

```powershell
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub
pwsh -File tool/WindowsBuild.ps1
```

`tool/WindowsSmoke.ps1` is for the GitHub Actions environment. See [building](https://github.com/Shashvat2005/Echo/blob/main/BUILDING.md) and the [Windows testing guide](https://github.com/Shashvat2005/Echo/blob/main/docs/WINDOWS.md) for native checks and limitations. Rust cross-type-checking on macOS does not establish Windows runtime readiness.

## Tests

Use generated fixtures. Run `cargo test --locked --manifest-path native/Cargo.toml`, `flutter analyze --no-pub` and `flutter test --no-pub`. Leave the live recycling test disabled.

## Troubleshooting

If a folder is inaccessible, check its permissions and drive availability. If a build fails, check the Visual Studio C++ workload, MSVC Rust target, Flutter installation and Inno Setup. Record native test failures with OS and filesystem details. Do not infer successful recycling or installer behavior from a successful build alone.
