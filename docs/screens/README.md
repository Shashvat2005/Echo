# Echo screen review

These are rendered Flutter widget captures with synthetic records and generated pixels. The paths, counts and photographs are illustrative. The captures exclude native window chrome, OS sheets and menus. The installed 0.2.1 release was also launched and inspected on macOS.

Compare [home before](before/home.png) and [after](after/light/home.png), [review before](before/review.png) and [after](after/dark/review.png), [confirmation before](before/cleanup.png) and [after](after/light/cleanup.png), and [photo comparison before](before/photos.png) and [after](after/light/photos.png). The new location list also has its own capture. The baseline progress harness included a debug ribbon. It was removed from the revised harness.

The macOS fixture command is `flutter test --no-pub --dart-define=ECHO_SNAPSHOTS=true test/screens_test.dart`. The output in .local/screens uses logical pixel sizes. Small is 830×575 at 1×, light is 1120×740 at 1×, dark is 1120×740 at 2×, and wide is 1728×1070 at 2×. The wide frame simulates a large window. Only the test view metrics change. No display or desktop settings change.

For the 0.3.0 release check, the native app was also inspected in dark appearance at its original size, then zoomed to the desktop for Preferences and restored. These live checks are separate from the saved, repeatable synthetic captures. The [review](../UX_REVIEW.md) records the changes and remaining manual checks.

## Project Vault in 0.4.0

[Open the Vault screenshots](vault/README.md). Regenerate with `flutter test --no-pub --dart-define=ECHO_VAULT_SNAPSHOTS=true test/vault_workflow_test.dart` on macOS. The harness renders four window sizes, invokes Rust on generated projects and writes to .local/vault-shots. The original before/after gallery documents earlier releases.

The build 6 review includes [folder search modes](folder-modes.png) and [tonal extremes in paired photos](photo-tones.png). These use deterministic UI fixtures.
