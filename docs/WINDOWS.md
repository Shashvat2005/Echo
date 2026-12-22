# Windows x64 testing

0.4.0 has Windows runner, native adapter, test and installer sources. The Rust tests type-check for x86_64-pc-windows-msvc from the development Mac using portable BLAKE3 and host SQLite discovery. No Windows executable was linked or run here. Neither the installer nor the Recycle Bin adapter has passed a Windows runtime check.

## Build on an isolated Windows 10 or 11 x64 machine

Install Flutter stable, Rust MSVC with rustfmt and Clippy, Visual Studio with Desktop development with C++, Python 3 and Inno Setup 6. Use a disposable local NTFS workspace outside AppData, Windows and Program Files. In PowerShell at the repository root, keep the generated fixture path for this session only.

```powershell
$fixture = Join-Path (Get-Location) ("build\echo-temp-" + [guid]::NewGuid())
New-Item -Path $fixture -ItemType Directory -Force | Out-Null
$env:TEMP = $fixture
$env:TMP = $fixture
flutter pub get
cargo fmt --manifest-path native/Cargo.toml --check
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path native/Cargo.toml
flutter analyze
flutter test
flutter build windows --release
python tool\smoke.py build\windows\x64\runner\Release\echo_core.dll
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" tool\windows.iss
```

Keep all files beside `build\windows\x64\runner\Release\echo.exe`. The installer target is `build\dist\Echo-0.4.0-x64.exe`. Stop on the first failure. The [workflow](../.github/workflows/desktop.yml) defines these checks and compilation on a Windows runner. No remote run was started.

## What to verify

- The Windows-only generated fixture exercises a hard link, a long path and the offline attribute. The extra-stream test uses a named NTFS stream. The DLL smoke test checks a duplicate scan, review without recycling, cached rescan, comparison and a confirmed copy into a generated folder. It verifies that a name conflict does not replace existing content.
- Launch the installed application on a disposable desktop. Test scaling, shell picker, opening, Explorer reveal, alerts, removable-drive removal and reconnect, junctions and cloud placeholders. Compare two clones, interrupt a merge and check History and both folders before any retry.
- The ignored live fixture is separate from ordinary CI. Only with authorization on an isolated Windows system, run `cargo test --locked --manifest-path native/Cargo.toml native_recycle_fixture -- --ignored --nocapture`. One unique generated target should enter the Recycle Bin. Confirm the item in the Shell, retained bytes, changed-file skip, cancellation, and journal records. Never empty the bin. Echo refuses UNC recycling. Check mapped drives separately.
- Validate install, upgrade and uninstall with generated profiles and data. Record OS, filesystem, tool versions and the outcomes. Keep the build local.

Project Vault adds ZIP creation and exclusive restore publication using MoveFileW. Test local paths, drive letters, UNC access, reparse points, alternate streams, long paths, reserved device names, case collisions, archive reimport, Explorer and explicit VS Code actions on Windows. Original-project recycling is blocked when metadata cannot be established. Exercise ordinary verified-copy recovery with disposable fixtures only. Do not infer Windows runtime readiness from Mac cross-checks.
