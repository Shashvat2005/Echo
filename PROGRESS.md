# Echo progress

## 0.4.0 build 7

Project Vault discovers project hierarchies, shows conservative exclusions and archives projects with independently verifiable inventories and manual restore guides. The [verification matrix](PROJECT_VAULT.md) separates source round trips from actual rebuilds. Build 7 rejects plans when a surrounding Git or workspace marker appears after preview.

The original development candidate passed 25 Rust tests on each of ARM64 and translated x86_64, 29 Flutter tests and four Vault layout runs. A separate live bin test is excluded from routine testing. Synthetic APFS checks covered free-space failure, archive creation, extraction, detachment, native recycling of one generated cache and recovery of an ordinary duplicate from a surviving copy. Original-project recycling was withheld where metadata could be lost. The [benchmark report](BENCHMARKS.md) describes the inputs and measurement boundaries.

## Cross-platform packaging

The public repository tracks shared features on main, with per-platform guides and release builds. Windows checks now include junction traversal and restrictions on network-drive recycling. The packaging workflow stages the x64 runtime and checks the installed application on a disposable runner. See [CI](https://github.com/Shashvat2005/Echo/actions) for execution status and [next acceptance milestones](NEXT_SESSION.md) for remaining risks.

## Native CI follow-up

Initial [Desktop CI](https://github.com/Shashvat2005/Echo/actions/runs/51145210080) and [Windows](https://github.com/Shashvat2005/Echo/actions/runs/51145557594) runs found four Vault failures. The ZIP writer defaulted to DOS metadata on Windows. Set the originating system explicitly for all payload and control entries and check that permission and type bits round-trip. The [macOS job](https://github.com/Shashvat2005/Echo/actions/runs/51145554663) was canceled before runner assignment due to hosted arm64 capacity. Use Intel hosted runners for universal builds with a selectable fallback on manual dispatch.

The second [Windows run](https://github.com/Shashvat2005/Echo/actions/runs/51346437002) passed all 25 active Rust tests. Flutter then exposed duplicated folder titles for Windows paths containing forward slashes. Both the selected and recently used folder lists now use platform-aware basenames. Added coverage for mixed separators, UNC shares and literal backslashes on macOS. The hosted installer probe also checks preservation of the real generated application database.
