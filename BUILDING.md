# Building Echo

Use the repository root on the target desktop. Both branches use the same code as main. Install Flutter 3.44.6 (Dart 3.12.2), Python 3, Git and rustup. Commit both dependency lockfiles. CI uses Rust 1.100.1.

## macOS

Install Xcode with the macOS SDK and finish first-run setup. Both Rust targets are required for a universal release. Xcode may start a build hook without the shell’s toolchain selection. Ensure the selected Rust binaries are first on the build path.

```sh
rustup toolchain install 1.100.1 --profile minimal --component clippy,rustfmt
export RUSTUP_TOOLCHAIN=1.100.1
rustup target add aarch64-apple-darwin x86_64-apple-darwin
export PATH="$(dirname "$(rustup which cargo)"):$PATH"
flutter doctor -v
```

## Windows x64

Install Visual Studio 2022 with Desktop development with C++, MSVC x64, the Windows SDK and CMake. Install PowerShell 7 and Inno Setup 6.7.4 to package. Select an isolated writable NTFS workspace. Keep test fixtures outside the checkout, AppData, Program Files and Windows. In PowerShell, replace the example drive if necessary.

```powershell
rustup toolchain install 1.100.1-x86_64-pc-windows-msvc --profile minimal --component clippy,rustfmt
$env:RUSTUP_TOOLCHAIN = "1.100.1-x86_64-pc-windows-msvc"
$env:TEMP = "C:\EchoFixtures-" + [guid]::NewGuid()
New-Item -ItemType Directory -Path $env:TEMP | Out-Null
$env:TMP = $env:TEMP
flutter doctor -v
```

## Shared checks

```sh
flutter pub get --enforce-lockfile
cargo fmt --manifest-path native/Cargo.toml --check
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path native/Cargo.toml
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
```

The native-assets hook builds the Rust library and bundles it for the target. Use the default Cargo target directory. Never run the ignored live recycling fixture as part of routine checks.

| Platform | Run | Package |
| --- | --- | --- |
| macOS | `flutter run -d macos` | [Build and verify the universal DMG](docs/RELEASE.md) |
| Windows | `flutter run -d windows` | [Build and verify the x64 installer](docs/WINDOWS.md) |
