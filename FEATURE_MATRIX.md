# Feature matrix

The installed macOS reference was version 9.2.6. Its accessible controls confirmed the workflows marked UI. Vendor claims come from [Nektony’s product description](https://nektony.com/duplicate-finder-free). The reference app was left on its original screen. No scan or removal was run there. Premium entitlements and internal algorithms were not tested.

| Capability | Reference evidence | Echo status |
|---|---|---|
| Multiple roots and scan configuration | UI folder picker, settings and file types | Picker, drop, recursion, hidden, size, extension, exclusions, workers, saved profiles, within/across roots |
| Duplicate files | UI and vendor | SQLite index, file identities, sampled and full BLAKE3, incremental reuse, progress, pause and cancel. Byte checks at cleanup |
| Results and selection | Vendor categories, preview, bulk rules | Search, sort, category, previews, page selection, keep rules, hard-link protection, protected folders, manual override. Named presets with tie-breaks and inside/outside scope. Metadata ranking remains incomplete |
| Compare files and folders | UI separate pair comparisons | Byte comparison for file pairs. Indexed folder suggestions for direct files with shared and subset counts, recursive pair comparison with renamed contents. Suggestions sample neighboring candidate folders and are not exhaustive |
| Merge folders | UI two inputs and Review | Preview, copy unique contents, skip verified matches, keep both names, no overwrite, source retained. Journal with interrupted status |
| Similar photos | UI sensitivity and look-alike toggle | Optional oriented dHash with BK-tree, paired previews and shared zoom. ImageIO HEIC/HEIF on macOS, selected EXIF fields and resolution hints. No calibrated quality score |
| Similar audio and video | UI audio toggle, video similarity not verified | Optional separate FFmpeg and ffprobe. Four time samples, audio band and frame hashes, duration filtering. Heuristic matches stay out of cleanup |
| Removal | Vendor review, history, Trash | Immutable preview and explicit confirmation. Revalidation and durable journal. macOS Trash and Windows recycle adapters implemented. Tested with a temporary quarantine substitute, no live bin test |
| History, reports and analytics | Vendor removal history, other features requested independently | Local SQLite scan and operation history, file type breakdown, CSV/HTML/JSON, cache clearing, separate fresh index after corruption. No automatic replay of interrupted moves |
| Automation | Echo requirement | Opt-in hourly, daily and weekly scans while open. No scheduled cleanup. Native local alerts implemented, delivery unverified |
| Packaging | Echo requirement | Local macOS 13+ universal DMG, native Windows source, CI and Inno Setup definition. Windows build, release signing and distribution unverified |
