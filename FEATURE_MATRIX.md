# Feature matrix

The installed macOS reference was version 9.2.6. Its accessible controls confirmed the workflows marked UI. Vendor claims come from [Nektony’s product description](https://nektony.com/duplicate-finder-free). The reference app was left on its original screen. No scan or removal was run there. Premium entitlements and internal algorithms were not tested.

| Capability | Reference evidence | Echo status |
|---|---|---|
| Multiple roots and scan configuration | UI folder picker, settings and file types | Picker, drop, recursion, hidden, size, extension, exclusions, workers, saved profiles, within/across roots |
| Duplicate files | UI and vendor | SQLite index, file identities, sampled and full BLAKE3, incremental reuse, progress, pause and cancel. Byte checks at cleanup |
| Results and selection | Vendor categories, preview, bulk rules | Search, sort, category, previews, page selection, keep rules, hard-link protection, manual override. Custom rule presets and metadata ranking remain incomplete |
| Compare files and folders | UI separate pair comparisons | Recursive pair comparison with renamed content, multiset overlap, subsets. No standalone two-file comparison yet |
| Merge folders | UI two inputs and Review | Preview, copy unique contents, skip verified matches, keep both names, no overwrite, source retained. Journal with interrupted status |
| Similar photos | UI sensitivity and look-alike toggle | Optional oriented dHash with BK-tree, paired previews and shared zoom. No HEIC, EXIF comparison or calibrated quality score |
| Similar audio and video | UI audio toggle, video similarity not verified | Optional separate FFmpeg and ffprobe. Four time samples, audio band and frame hashes, duration filtering. Heuristic matches stay out of cleanup |
| Removal | Vendor review, history, Trash | Immutable preview and explicit confirmation. Revalidation and durable journal. macOS Trash and Windows recycle adapters implemented. Tested with a temporary quarantine substitute, no live bin test |
| History, reports and analytics | Vendor removal history, other features requested independently | Local SQLite scan and operation history, file type breakdown, CSV/HTML/JSON, cache clearing. No automatic resume of interrupted moves |
| Packaging | Echo requirement | Local universal DMG, native Windows source, CI and Inno Setup definition. Windows build, release signing and distribution unverified |
