# Echo maintenance handoff

Start with [progress](PROGRESS.md), [feature evidence](FEATURE_MATRIX.md) and the relevant platform guide. Develop on main. Maintain the macos and windows branches from the shared tree and the corresponding README templates. Keep every previously distributed artifact intact. Use only disposable, generated data for tests, and never empty a system bin.

## Build 7 checkpoint

After the Windows fixes, the runs were [Desktop CI](https://github.com/Shashvat2005/Echo/actions/runs/51348156177) at `3f42981`, [macOS](https://github.com/Shashvat2005/Echo/actions/runs/51348156269) at `eedd2b7` and [Windows](https://github.com/Shashvat2005/Echo/actions/runs/51348156499) at `130dde2`. Windows passed installation, launch, reinstall and uninstall. For the subsequent macOS toolchain fix, check the latest native runs on all three branches, follow [release verification](docs/releasing.md) and check the tag and any existing draft before publication.

## Next acceptance milestones

- Verify picker acceptance, drag and drop, Finder and Explorer, permission changes across relaunch and scan through recovery on disposable user accounts. The native macOS picker remained disabled under automation.
- Test physical removable and network storage, reconnects, stale paths and the small interval between final verification and the OS bin call. A virtual APFS image cannot establish physical-device behavior.
- Preserve fail-closed behavior for parent workspace markers, links, extra streams and uncertain metadata. Test metadata fidelity before expanding original-project recycling. Never automatically clean based on media similarity.
- On Windows 10 and 11 x64, verify a version-to-version upgrade, native picker, Explorer and recovery. Automated checks on Windows Server 2022 covered a same-version reinstall.
- Distribution signing, notarization and a license decision remain open.
