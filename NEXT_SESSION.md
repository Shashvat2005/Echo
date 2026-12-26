# Echo maintenance handoff

Start with [progress](PROGRESS.md), [feature evidence](FEATURE_MATRIX.md) and the relevant platform guide. Develop on main. Maintain the macos and windows branches from the shared tree and the corresponding README templates. Keep every previously distributed artifact intact. Use only disposable, generated data for tests, and never empty a system bin.

## Compare and merge

[Build 9](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.2-build.9) is published on both platforms with the updated comparison interface. [Joint verification](https://github.com/Shashvat2005/Echo/actions/runs/51940631462) passed for main `d0c345f`, macos `6df55e7` and windows `7bfccd0`. The released installers and checksums are in `build/dist/0.4.2+9/` locally. The next useful check is a hands-on comparison of two disposable folders on different drives. Keep release tags immutable. Stage native jobs together using [the release guide](docs/releasing.md). The comparison controls use the existing native token and paged preview. Filters never restrict a confirmed plan.

## Windows scan investigation

[Build 8](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.1-build.8) targets main `ac1f3f0`. The [Windows installer](https://github.com/Shashvat2005/Echo/actions/runs/51585866386) is from `5023ea9`. [Build 7](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.0-build.7) remains available. Review [measurements](BENCHMARKS.md) before changing the scanner. The 10 files/s report needs a live aggregate report from the affected laptop. Check whether enumeration, attribute opens, SQLite or hashing dominates. Keep the index and security settings intact for the first comparison. The 100,000-file native Windows cold exact run improved from 158.81 to 26.55 seconds. The universal DMG from `2c65d57` now shares the same release and checksum file. See the [joint verification run](https://github.com/Shashvat2005/Echo/actions/runs/51936085686).

## Next acceptance milestones

- Verify picker acceptance, drag and drop, Finder and Explorer, permission changes across relaunch and scan through recovery on disposable user accounts. The native macOS picker remained disabled under automation.
- Test physical removable and network storage, reconnects, stale paths and the small interval between final verification and the OS bin call. A virtual APFS image cannot establish physical-device behavior.
- Preserve fail-closed behavior for parent workspace markers, links, extra streams and uncertain metadata. Test metadata fidelity before expanding original-project recycling. Never automatically clean based on media similarity.
- On Windows 10 and 11 x64, verify a version-to-version upgrade, native picker, Explorer and recovery. Automated checks on Windows Server 2022 covered a same-version reinstall.
- Distribution signing, notarization and a license decision remain open.
