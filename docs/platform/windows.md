# Echo for Windows

Echo finds duplicate files, compares folders, and archives development projects locally. The x64 development build targets Windows 10 and 11. [Automated installation and launch](https://github.com/Shashvat2005/Echo/actions/runs/51348156499) passed on Windows Server 2022. Interactive testing on both desktop versions is still open. Evaluate with disposable copies.

[Source and documentation](https://github.com/Shashvat2005/Echo/tree/main) · [macOS](https://github.com/Shashvat2005/Echo/tree/macos) · [Project Vault guide](https://github.com/Shashvat2005/Echo/blob/main/PROJECT_VAULT.md)

![Echo review screen rendered with synthetic data on macOS](https://raw.githubusercontent.com/Shashvat2005/Echo/main/docs/screens/after/light/review.png)

## Downloads

| Platform | Installer | SHA-256 |
| --- | --- | --- |
| macOS universal | [Echo 0.4.0+7 DMG](https://github.com/Shashvat2005/Echo/releases/download/v0.4.0-build.7/Echo-0.4.0%2B7-macOS-Universal.dmg) | [Checksum file](https://github.com/Shashvat2005/Echo/releases/download/v0.4.0-build.7/SHA256SUMS.txt) |
| Windows x64 | [Echo 0.4.1+8 Setup](https://github.com/Shashvat2005/Echo/releases/download/v0.4.1-build.8/Echo-0.4.1%2B8-Windows-x64-Setup.exe) | [Checksum file](https://github.com/Shashvat2005/Echo/releases/download/v0.4.1-build.8/SHA256SUMS.txt) |

[Windows scan diagnostics](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.1-build.8) · [Build 7 for macOS and Windows](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.0-build.7)

## Installation

Compare the installer hash with the release checksum using PowerShell. Run Setup, choose a per-user directory and optionally add a desktop shortcut. Use Windows Installed apps to uninstall. Confirm the source before trusting an unsigned package. Keep SmartScreen enabled.

## Measuring a slow scan

Build 8 adds **Copy scan diagnostics** while a scan is running. In Review, select the speedometer beside Export. Paste the report into a text file. It includes timings and counters without filenames or paths. Compare the same folder with photo and media options off and on. Note whether the index was warm and whether the drive was local or external.

## Access and recovery

Folder access depends on Windows permissions and the availability of each drive. Reconnect removable drives and review a fresh preview if a location changes. Physical removable drives and network volumes still need hands-on testing.

Eligible duplicate cleanup requires review, confirmation and the native Recycle Bin. If recycling fails, Echo stops without permanently deleting the file. Live Recycle Bin and recovery tests are still open. History supports verified-copy recovery for eligible recent operations. The Recycle Bin is needed for original metadata and older operations. Check source and destination before retrying an interrupted operation.

Project Vault inventories development projects and creates verified ZIP archives while keeping originals by default. Review exclusions and retain an independent backup. ZIPs are unencrypted and do not preserve all filesystem metadata. Original-project recycling is withheld when metadata cannot be established. A generated project passed discovery, exclusion, archive verification and restore through the installed Windows DLL. [See the Vault screenshots](https://github.com/Shashvat2005/Echo/tree/main/docs/screens/vault).

## Build and verify

Install Flutter 3.44.6, Rust 1.100.1 with the x64 MSVC target, Visual Studio 2022 with Desktop development with C++, and Inno Setup 6.7.4. From PowerShell at the repository root, run the following commands.

```powershell
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub
pwsh -File tool/WindowsBuild.ps1
```

`tool/WindowsSmoke.ps1` is for the GitHub Actions environment. See [building](https://github.com/Shashvat2005/Echo/blob/main/BUILDING.md) and the [Windows testing guide](https://github.com/Shashvat2005/Echo/blob/main/docs/WINDOWS.md) for native checks and limitations. The workflow compares installed files with the release bundle, launches Echo, then checks the generated database after reinstall and uninstall.

## Tests

Use generated fixtures. Run `cargo test --locked --manifest-path native/Cargo.toml`, `flutter analyze --no-pub` and `flutter test --no-pub`. Leave the live recycling test disabled.

## Troubleshooting

If a folder is inaccessible, check its permissions and drive availability. If a build fails, check the Visual Studio C++ workload, MSVC Rust target, Flutter installation and Inno Setup. Record native test failures with OS and filesystem details. Do not infer successful recycling or installer behavior from a successful build alone.
