# Echo desktop review · 0.3.0

Used Impeccable 4.13.8 for the brief, critique, visual system, native Flutter implementation review and final refinement. The intended user compares files across computers and external drives. The working question was whether someone could tell which copy would remain when two names were identical. The project uses a native Flutter implementation and fixture renders. No browser-based design detector was run.

## Findings and changes

| Task | Initial problem | Change and evidence |
|---|---|---|
| Choose locations | The first step competed with settings. | Grouped drop and picker actions, introduced a folder illustration, deferred advanced controls and surfaced recent scans. Compare [before](screens/before/home.png) and [after](screens/after/light/home.png). |
| Follow progress | Path and totals were difficult to separate from controls. | Staged [progress](screens/after/dark/progress.png) groups measured work, speed, elapsed time and cancellation. Counters wait for actual data. |
| Inspect results | The same filename repeated with weak path hierarchy. | Paired [storage totals](screens/after/light/storage.png) with a lazy [file list](screens/after/dark/review.png), inspector, keyboard movement and persistent totals. |
| Confirm cleanup | Paths and actions could be confused in a dense dialog. | Full path and labeled destination per row. Compare [before](screens/before/cleanup.png) and [after](screens/after/light/cleanup.png). Escape cancels. A test selects the second item via keyboard and verifies both paths in the correct order. |
| Compare media | Quality and zoom context were difficult to retain. | [Paired pictures](screens/after/wide/photos.png) share zoom and include measured metadata. Edge contrast is a hint. Similarity has no removal action. |
| Merge folders | Misaligned columns made side and conflict decisions difficult to follow. | Build 9 pairs [matches and unique files](screens/build-9/comparison.png) and shows [the proposed copies](screens/build-9/merge.png) with conflict choices. The confirmation covers every page even when the view is filtered. |
| Return to a task | Long settings and prior operations took time to find. | Added [preference search](screens/after/small/preferences.png), clear empty results, [history](screens/after/light/history.png) and [operation details](screens/after/dark/operations.png). |

The first finish review requested fixes to path prominence, explicit destinations and comparison alignment. The second review accepted those three fixes. That verdict covers the rendered changes only.

## Assessment

These are qualitative engineering judgments on a 0–4 scale from unusable to verified across intended platforms. They are not participant ratings or accessibility certification.

| Area | 0.2.1 | 0.3.0 | Remaining check |
|---|---:|---:|---|
| Accessibility | 2 | 3 | VoiceOver, Narrator, large type, focus sequence, contrast across disabled states |
| Performance | 2 | 3 | Foreground scroll while scanning, memory on varied filesystems |
| Appearance | 2 | 3 | Windows fonts, native permission sheets and high contrast |
| Platform conventions | 2 | 3 | Actual picker acceptance, Quick Look, Explorer, system alerts |
| Adaptive layout | 2 | 3 | Continuous resizing on multiple physical monitors and mixed Windows DPI |

The [capture set](screens/README.md) covers 18 baseline and 19 revised states in four configurations. The final macOS app launched at 1120×740 logical pixels in dark appearance. Its zoomed Preferences window showed version 0.3.0. Returning to New scan restored the original window size. The picker showed the synthetic folder but Open remained disabled under automation. No user folder was selected. The empty launch view leaves room for recent folders and selected locations. The current automated captures omit OS sheets, hover sweeps and some transient errors. Screen-reader and disconnect testing remain open.

## Project Vault in 0.4.0

The default Savings order puts projects with the most high-confidence exclusions first. Compact layouts wrap the header and preserve the selection controls. The second review addressed overflow, guide scrolling and the distinction between restored source and pending dependency work. The [Vault gallery](screens/vault/README.md) uses generated projects and the real native bridge with injected folder choices. The [additional captures](screens/README.md) show direct and recursive folder review and paired photo tones. These captures do not validate native permission sheets or screen readers.
