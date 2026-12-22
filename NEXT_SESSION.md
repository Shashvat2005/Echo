# Echo maintenance handoff

Start with [progress](PROGRESS.md), [feature evidence](FEATURE_MATRIX.md) and the relevant platform guide. Develop on main. Maintain the macos and windows branches from the shared tree and the corresponding README templates. Keep every previously distributed artifact intact. Use only disposable, generated data for tests, and never empty a system bin.

## Next acceptance milestones

- Verify picker acceptance, drag and drop, Finder and Explorer, permission changes across relaunch and scan through recovery on disposable user accounts. The native macOS picker remained disabled under automation.
- Test physical removable and network storage, reconnects, stale paths and the small interval between final verification and the OS bin call. A virtual APFS image cannot establish physical-device behavior.
- Preserve fail-closed behavior for parent workspace markers, links, extra streams and uncertain metadata. Test metadata fidelity before expanding original-project recycling. Never automatically clean based on media similarity.
- Check native Windows CI and installer evidence before advertising support. Physical Intel testing, distribution signing, notarization and a license decision remain open.
