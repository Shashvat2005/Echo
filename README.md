# Echo

An offline duplicate file finder for macOS and Windows. This is a development build. Use generated copies for evaluation. Native recycling and Windows integration still need platform testing.

## Build
Use Flutter stable with Dart 3.12 or later and a current stable Rust toolchain. The development Mac used Flutter 3.44.6, Dart 3.12.2, Xcode 27.3 and Rust 1.100.1. In this workspace, run `source .local/env` from the repository root if Rust is not on PATH. On other systems use a normal rustup installation.

```sh
flutter pub get
cargo test --locked --manifest-path native/Cargo.toml
flutter analyze
flutter test
```

Echo requires macOS 13 or later. For macOS builds install both Rust targets with `rustup target add aarch64-apple-darwin x86_64-apple-darwin`. Run `flutter run -d macos`. Run `tool/dmg.sh` for a local release disk image in build/dist. It verifies the local signature, both CPU slices of the runner and frameworks, a generated scan through the bundled library and the image checksum. It leaves existing images untouched. The project uses a scoped lipo compatibility script for Xcode 27.3 that checks each requested slice individually. The local image is not notarized.

On Windows 10/11 x64 install Visual Studio with Desktop development with C++, Flutter and Rust MSVC. Use `flutter run -d windows` or `flutter build windows --release`, then compile tool/windows.iss with Inno Setup 6. Keep the entire Release directory together.

## Use
Choose one or more folders and expand Scan settings to adjust scope, filters, image matching and workers. Save reusable configurations under Profiles. Review groups and inspect the paths selected for recycling. Select page applies a retention rule to the displayed page. Use Custom selection to restrict the page to copies inside or outside a folder, combine retention and tie-breaking rules and save a named preset. Selection requires a separate review and confirmation. History records attempts. Compare uses a separate two-folder preview and never moves the source.

For a manual comparison, open Compare and choose Files or Folders. Folder suggestions in Review use direct, indexed files and can omit matches. Compare tree includes descendants. In Preferences, add protected folders before reviewing copies. A profile can run hourly, daily or weekly while Echo is open. Scheduled scans only update History. Local completion alerts are opt-in.

Image comparison uses Rust decoders and macOS ImageIO for HEIC/HEIF. Optional video and audio analysis looks for ffmpeg and ffprobe in /opt/homebrew/bin, /usr/local/bin or /usr/bin on macOS, and C:\Program Files\FFmpeg\bin or C:\ffmpeg\bin on Windows. Access may be restricted by sandbox policies. No downloads occur during scanning. Paths and hashes persist in a local SQLite file shown in Preferences. macOS can require selecting a folder again after relaunch. See FEATURE_MATRIX.md and PROGRESS.md for verification limits.

## Recovery
An interrupted scan is marked in History. Choose Reuse settings to rescan. Check the source and destination for interrupted operations. Echo does not replay them automatically. If SQLite reports a corrupt index, Start a new index creates a separate database and preserves the previous files. Restore protection preferences before resuming cleanup.
