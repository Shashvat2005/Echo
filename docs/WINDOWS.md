# Windows x64 testing

0.4.0 has Windows runner, native adapter, test and installer sources. The Rust tests type-check for x86_64-pc-windows-msvc from the development Mac using portable BLAKE3 and host SQLite discovery. No Windows executable was linked or run here. Neither the installer nor the Recycle Bin adapter has passed a Windows runtime check.

## Build on an isolated Windows 10 or 11 x64 machine

Follow [the toolchain and generated fixture setup](../BUILDING.md), including the shared checks. Build from PowerShell at the repository root.

```powershell
flutter build windows --release --no-pub
python tool/smoke.py build/windows/x64/runner/Release/echo_core.dll
pwsh -File tool/WindowsBuild.ps1
```

Keep the full Release tree together. The packaging script stages x64 MSVC runtime DLLs and uses Inno Setup to create `build/dist/Echo-0.4.0+7-Windows-x64-Setup.exe`. The [Windows workflow](../.github/workflows/build-windows.yml) runs installed-file, GUI launch, repair and uninstall checks in a disposable hosted environment. Run the smoke script only there. The installer is per-user and includes Start menu shortcuts and an optional desktop shortcut. Keep a backup before upgrading. SmartScreen may warn about an unsigned development build.

## What to verify

- The Windows-only generated fixture exercises a hard link, a long path and the offline attribute. The extra-stream test uses a named NTFS stream. The DLL smoke test checks a duplicate scan, review without recycling, cached rescan, comparison and a confirmed copy into a generated folder. It verifies that a name conflict does not replace existing content.
- Launch the installed application on a disposable desktop. Test scaling, shell picker, opening, Explorer reveal, alerts, removable-drive removal and reconnect, junctions and cloud placeholders. Compare two clones, interrupt a merge and check History and both folders before any retry.
- The ignored live fixture is separate from ordinary CI. Only with authorization on an isolated Windows system, run `cargo test --locked --manifest-path native/Cargo.toml native_recycle_fixture -- --ignored --nocapture`. One unique generated target should enter the Recycle Bin. Confirm the item in the Shell, retained bytes, changed-file skip, cancellation, and journal records. Never empty the bin. Echo refuses UNC recycling. Check mapped drives separately.
- Validate install, upgrade and uninstall with generated profiles and data. Record OS, filesystem, tool versions and the outcomes. Keep the build local.

Project Vault adds ZIP creation and exclusive restore publication using MoveFileW. Test local paths, drive letters, UNC access, reparse points, alternate streams, long paths, reserved device names, case collisions, archive reimport, Explorer and explicit VS Code actions on Windows. Original-project recycling is blocked when metadata cannot be established. Exercise ordinary verified-copy recovery with disposable fixtures only. Do not infer Windows runtime readiness from Mac cross-checks.
