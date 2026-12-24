<p align="center"><img src="assets/mark.png" width="92" alt="Echo logo"></p>

# Echo

Find duplicate files, compare folders across drives and archive development projects. Echo works locally and shows which files will stay before you approve a change.

[![Desktop CI](https://github.com/Shashvat2005/Echo/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Shashvat2005/Echo/actions/workflows/ci.yml)
![Build](https://img.shields.io/badge/0.4.1%2B8-development-12675B)
![macOS](https://img.shields.io/badge/macOS-13%2B%20universal-25464C)
![Windows](https://img.shields.io/badge/Windows-x64%20target-25464C)

## Downloads

| Platform | Installer | SHA-256 |
| --- | --- | --- |
| macOS universal | [Echo 0.4.0+7 DMG](https://github.com/Shashvat2005/Echo/releases/download/v0.4.0-build.7/Echo-0.4.0%2B7-macOS-Universal.dmg) | [Checksum file](https://github.com/Shashvat2005/Echo/releases/download/v0.4.0-build.7/SHA256SUMS.txt) |
| Windows x64 | [Echo 0.4.1+8 Setup](https://github.com/Shashvat2005/Echo/releases/download/v0.4.1-build.8/Echo-0.4.1%2B8-Windows-x64-Setup.exe) | [Checksum file](https://github.com/Shashvat2005/Echo/releases/download/v0.4.1-build.8/SHA256SUMS.txt) |

[Windows scan diagnostics](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.1-build.8) · [Build 7 for macOS and Windows](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.0-build.7)

> **Development preview.** Evaluate with generated folders or disposable copies. Keep independent backups. Avoid using this build for personal file cleanup.

![Review exact duplicate locations and choose a surviving copy](docs/screens/after/light/review.png)

## Compare files and folders

- **Exact duplicates** – Review matching content even when filenames differ. Compare size, location and modification time. Apply retention rules, protect locations and inspect the proposed changes.
- **Folders** – Look for shared content across locations. Switch from quick suggestions to paged direct or recursive results. Preview conflicts before copying unique files.
- **Photos and media** – Inspect paired images with linked zoom, tonal extremes and limited EXIF details. Video and audio hints require local FFmpeg tools. Similarity never authorizes cleanup.
- **Recovery** – History records attempts and interruptions. Eligible completed operations can restore file contents from a verified surviving copy without replacing an existing file.

## Project Vault

Start with **Savings** to see which projects have the most confidently identified generated files. Expand a workspace to review nested projects without counting them twice. Inspect the exact exclusions and sensitive files before creating a ZIP.

![Project Vault inventory ordered by estimated savings](docs/screens/vault/dark-projects.png)

**Archive project** keeps the source. Each ZIP contains a machine-readable manifest and a restoration guide. Echo checks retained bytes, reopens the archive and checks the source again. The library can verify, import and extract ZIPs into new folders. Dependency commands are suggestions and never execute automatically.

**Clean project** requires approval for eligible artifacts. **Archive and free space** requires another confirmation after verification. Incomplete metadata or linked history can prevent this step. Many installed dependencies are intentionally retained.

Detection includes Flutter, Dart, Node.js, React, Next.js, Vue, Angular, Python, Java, Kotlin, Spring Boot, Maven, Gradle, Android, Rust, Go, Swift, C/C++, .NET, PHP, Ruby and Unity. Detection, exclusion and rebuild coverage differ. See the [ecosystem matrix](PROJECT_VAULT.md), [Vault gallery](docs/screens/vault/README.md) and [desktop captures](docs/screens/README.md).

## Architecture

```mermaid
flowchart TD
    UI[Flutter desktop · Riverpod] -->|Dart FFI and isolates| Core[Rust engine]
    UI -->|Platform channels| Shell[Finder and Explorer]
    Core --> Scan[Rayon scans · BLAKE3 · media review]
    Core --> Vault[ZIP64 · manifest · restore]
    Core --> Store[(SQLite index and journal)]
    Core -->|Confirmed plan and fresh checks| Bin[Native Trash or Recycle Bin]
```

The Dart build hook bundles the Rust library. The [architecture notes](ARCHITECTURE.md) describe caching, platform boundaries and operation locking.

## Build and test

Install Flutter 3.44.6 and Rust 1.100.1 with rustfmt and Clippy. Use Xcode on macOS or Visual Studio 2022 with Desktop development with C++ on Windows. Follow [the build guide](BUILDING.md) for platform setup and test directories.

```sh
flutter pub get --enforce-lockfile
cargo fmt --manifest-path native/Cargo.toml --check
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path native/Cargo.toml
flutter analyze --no-pub
flutter test --no-pub
```

Run `flutter run -d macos` or `flutter run -d windows`. Package a universal app with `tool/dmg.sh`. For Windows run `flutter build windows --release` followed by `pwsh -File tool/WindowsBuild.ps1`.

## Measurements

Single generated-data runs on an Apple M2 Pro with 16 GB of memory and local APFS. Results depend on the filesystem, caches and file mix.

| Workload | Observed result |
| --- | --- |
| 10,000-file duplicate scan | 428 ms initial, 185 ms warm |
| 3,003-file project | 50,564,134 bytes → 16,367,119-byte verified ZIP |
| Write, verify and recheck | 612.2 ms |
| Verify and restore | 565.4 ms |

The ZIP was **67.63% smaller** through exclusions and compression. The original remained, so no physical space was reclaimed. [Methodology and additional results](BENCHMARKS.md)

## Privacy and limitations

The SQLite database can contain paths, hashes and optional access bookmarks. Both the database and project ZIPs are unencrypted. An archive can include secrets. Keep exports private and review restored source before running it.

Exact cleanup requires a confirmed plan, an independent survivor, fresh identity and byte checks, a journal and a native bin. There is no permanent-delete fallback. Another program can still change a path after the final check. OS bin retention and filesystem metadata vary. See [safety and coverage](FEATURE_MATRIX.md) and [security reporting](SECURITY.md).

## Roadmap and contributions

Next priorities are interactive recovery tests on both desktops, removable-drive reconnects, better metadata preservation and distribution signing. [Contribute on main](CONTRIBUTING.md) with a reproducible generated fixture and the relevant platform checks. [Change history](CHANGELOG.md) · [Release process](docs/releasing.md)
