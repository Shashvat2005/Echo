# Echo progress

## 0.4.0 build 7

Project Vault discovers project hierarchies, shows conservative exclusions and archives projects with independently verifiable inventories and manual restore guides. The [verification matrix](PROJECT_VAULT.md) separates source round trips from actual rebuilds. Build 7 rejects plans when a surrounding Git or workspace marker appears after preview.

The original development candidate passed 25 Rust tests on each of ARM64 and translated x86_64, 29 Flutter tests and four Vault layout runs. A separate live bin test is excluded from routine testing. Synthetic APFS checks covered free-space failure, archive creation, extraction, detachment, native recycling of one generated cache and recovery of an ordinary duplicate from a surviving copy. Original-project recycling was withheld where metadata could be lost. The [benchmark report](BENCHMARKS.md) describes the inputs and measurement boundaries.

## Cross-platform packaging

The public repository tracks shared features on main, with per-platform guides and release builds. Windows checks now include junction traversal and restrictions on network-drive recycling. The packaging workflow stages the x64 runtime and checks the installed application on a disposable runner. See [CI](https://github.com/Shashvat2005/Echo/actions) for execution status and [next acceptance milestones](NEXT_SESSION.md) for remaining risks.

## Native CI follow-up

Initial [Desktop CI](https://github.com/Shashvat2005/Echo/actions/runs/51145210080) and [Windows](https://github.com/Shashvat2005/Echo/actions/runs/51145557594) runs found four Vault failures. The ZIP writer defaulted to DOS metadata on Windows. Set the originating system explicitly for all payload and control entries and check that permission and type bits round-trip. The [macOS job](https://github.com/Shashvat2005/Echo/actions/runs/51145554663) was canceled before runner assignment due to hosted arm64 capacity. Use Intel hosted runners for universal builds with a selectable fallback on manual dispatch.

The second [Windows run](https://github.com/Shashvat2005/Echo/actions/runs/51346437002) passed all 25 active Rust tests. Flutter then exposed duplicated folder titles for Windows paths containing forward slashes. Both the selected and recently used folder lists now use platform-aware basenames. Added coverage for mixed separators, UNC shares and literal backslashes on macOS. The hosted installer probe also checks preservation of the real generated application database.

## Build 7 native verification

The [Windows x64 build](https://github.com/Shashvat2005/Echo/actions/runs/51348156499) at `130dde2ad6eef621d6206e769126afb43dde8a2f` passed 25 Rust tests, Flutter analysis and 30 Flutter tests on Windows Server 2022. The live bin test stayed disabled. The runner verified the installed bundle against the build and exercised the packaged and installed Rust DLLs. The installer test opened the application and confirmed that reinstall and uninstall preserved the generated database and that uninstall removed the executable. An independent download matched the workflow digest and recorded commit.

On the [Intel runner](https://github.com/Shashvat2005/Echo/actions/runs/51346438175), tests passed but the nested Xcode build could not locate the ARM standard library. CI now binds the pinned Rust toolchain to the checkout, prepends its binaries and compiles a small program for both architectures with the environment override unset. Both local compilation probes passed.

## 0.4.1 build 8 · Windows scan diagnostics

[Native Windows](https://github.com/Shashvat2005/Echo/actions/runs/51585866386) passed 27 Rust tests, 30 Flutter tests and installed application checks. Local macOS passed 26 Rust and 30 Flutter tests. The live bin fixture remained disabled. Windows discovery uses metadata-only handles with fresh stamp checks. Scan transactions now batch up to 16,384 rows independently of the 256-file hashing window. WAL and full synchronous writes remain enabled. Compare [10,000 files](https://github.com/Shashvat2005/Echo/actions/runs/51585866397) and [100,000 files](https://github.com/Shashvat2005/Echo/actions/runs/51585866042) with [benchmark notes](BENCHMARKS.md). The extreme real-world slowdown remains unconfirmed.

## 0.4.1 build 8 · macOS and Windows

The [same Build 8 release](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.1-build.8) now includes the original universal macOS package from `2c65d57` and the unchanged Windows installer from `5023ea9`. [Joint validation](https://github.com/Shashvat2005/Echo/actions/runs/51936085686) checked both sources and launched Echo on a hosted Mac. Both engine slices passed local generated-fixture tests. Both public downloads matched SHA256SUMS.txt. The DMG is ad hoc signed and unnotarized.

## 0.4.2 build 9 · Compare and merge

Folder and file comparison share two drop targets. The folder results pair filenames by content with visible filter counts. Copy previews show the direction, conflict policy and total planned copies across all pages. Policy changes regenerate the plan. Errors and swaps clear stale confirmations. Native comparison, identity checks and copy protections are unchanged. All 33 local Flutter tests passed, including generated native paging and stale token checks. Analysis passed and the four layout captures exercised setup, results and preview. Release staging now requires both matching platform packages.

[Desktop CI](https://github.com/Shashvat2005/Echo/actions/runs/51937098816) passed on `d0c345f`. The [universal DMG](https://github.com/Shashvat2005/Echo/actions/runs/51937099076) from `6df55e7` and [x64 installer](https://github.com/Shashvat2005/Echo/actions/runs/51937098744) from `7bfccd0` passed [joint staging and launch](https://github.com/Shashvat2005/Echo/actions/runs/51940631462) without creating a release. Checksums and both packaged Mac engine slices passed locally. A local Flutter test with the real Rust engine paired renamed files, cancelled without writing and then copied only the new file with conflicts skipped. See [comparison](docs/screens/build-9/comparison.png) and [merge preview](docs/screens/build-9/merge.png) with generated data.

Published [Echo 0.4.2 — Build 9](https://github.com/Shashvat2005/Echo/releases/tag/v0.4.2-build.9) as a development pre-release at `d0c345f`. Verified the GitHub asset digests and downloaded both installers and SHA256SUMS.txt anonymously. Both checksums matched. Build 8 remains available.
