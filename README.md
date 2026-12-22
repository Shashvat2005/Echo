# Echo 0.4.0

Echo finds duplicate files, compares folders and archives development projects across locations you select. All three workflows run locally. The local macOS development build is for evaluation with generated copies. Avoid personal cleanup. The macOS native adapter passed a disposable Trash test. Picker confirmation and the complete sandboxed cleanup workflow still need manual testing. Windows is source-only.

See [feature evidence](FEATURE_MATRIX.md), [before and after screens](docs/screens/README.md), [benchmarks](BENCHMARKS.md), [macOS verification](docs/RELEASE.md) and [Windows build steps](docs/WINDOWS.md).

## Project Vault
Choose **Project Vault** in the sidebar. Select locations, compare estimated exclusions, inspect projects and prepare an exact preview. Archive project keeps the original. Clean project and Archive and free space have separate safeguards. Reopen ZIPs in Archive library to verify, import or restore source. Echo never installs dependencies. ZIPs are unencrypted. Keep the original and an independent backup.

Read [Project Vault](PROJECT_VAULT.md) for technology support, exclusion evidence, archive limits and tested builds. See the [screenshots](docs/screens/vault/README.md). Ordinary photos and RAW files remain available through the filesystem. Managed Apple Photos libraries are protected and integration is out of scope.

## Build
Use Flutter stable with Dart 3.12 or later and a current stable Rust toolchain. The development Mac used Flutter 3.44.6, Dart 3.12.2, Xcode 27.3 and Rust 1.100.1. In this workspace, run `source .local/env` from the repository root if Rust is not on PATH. On other systems use a normal rustup installation.

```sh
flutter pub get
cargo test --locked --manifest-path native/Cargo.toml
flutter analyze
flutter test
```

Echo requires macOS 13 or later. For macOS builds install both Rust targets with `rustup target add aarch64-apple-darwin x86_64-apple-darwin`. Run `flutter run -d macos`. Run `tool/dmg.sh` for a local release disk image in build/dist. The current package is `Echo-0.4.0+7.dmg`. Earlier images remain alongside it. The script verifies the local signature and entitlements, both CPU slices of the runner and frameworks, a generated scan, merge and project round trip through the bundled library and the image checksum. Run `tool/verify_macos.sh` to check an existing mounted-image build. It leaves existing images untouched. The project uses a scoped lipo compatibility script for Xcode 27.3 that checks each requested slice individually. The local image is not notarized.

On Windows 10/11 x64 install Visual Studio with Desktop development with C++, Flutter and Rust MSVC. Use `flutter run -d windows` or `flutter build windows --release`, then compile tool/windows.iss with Inno Setup 6. Keep the entire Release directory together.

## Use
Choose one or more folders and expand Scan settings to adjust scope, filters, image matching and workers. Choose Save settings to create a profile. On macOS, Remember read access on this Mac stores optional read-only bookmarks for the chosen folders. Remove the profile to release its remembered access. Reconnect missing drives and select changed folders again. Review groups and inspect the paths selected for recycling. Select page applies a retention rule to the displayed page. Use Custom selection to restrict the page to copies inside or outside a folder, combine retention and tie-breaking rules and save a named preset. Selection requires a separate review and confirmation. History records attempts. Compare uses a separate two-folder preview and never moves the source.

For a manual comparison, open Compare and choose Files or Folders. In Review → Folders, choose **Quick suggestions** to sample nearby matches or **All folder pairs** to list direct overlaps across the scan. **Include subfolders** counts descendants while excluding ancestor versus descendant pairs. Use Compare for a fresh check. Merge previews let you keep both names or skip conflicting names. Copies preserve file content only. Check source metadata before relying on a copy. Photo and media similarity respect the selected root scope. Photo previews report the percentage of sampled pixels near black and white. In Preferences, add protected folders before reviewing copies. A profile can run hourly, daily or weekly while Echo is open. Scheduled scans only update History. Local completion alerts are opt-in.

Image comparison uses Rust decoders and macOS ImageIO for HEIC/HEIF. Optional video and audio analysis looks for ffmpeg and ffprobe in /opt/homebrew/bin, /usr/local/bin or /usr/bin on macOS, and C:\Program Files\FFmpeg\bin or C:\ffmpeg\bin on Windows. Access may be restricted by sandbox policies. No downloads occur during scanning. Paths, fingerprints and optional bookmarks persist in a local SQLite file without application-level encryption. Preferences shows its location. Keep that index private. Only exact-file groups can enter duplicate cleanup. Similarity, resolution and edge contrast are inspection hints. Recovered space depends on shared storage and bin retention. macOS can require selecting a folder again after relaunch. See FEATURE_MATRIX.md and PROGRESS.md for verification limits.

## Recovery
**History → File operations → Restore copy** can recreate file contents for newly recorded successful duplicate recycling. Confirm both paths. The retained copy and original parent must still match. The destination must be empty. Use the OS bin for the original metadata and for older operations without proof. This action leaves the bin untouched.

An interrupted scan is marked in History. Choose Reuse settings to rescan. Check the source and destination for interrupted operations. Echo does not replay them automatically. If SQLite reports a corrupt index, Start a new index creates a separate database and preserves the previous files. Restore protection preferences before resuming cleanup.
