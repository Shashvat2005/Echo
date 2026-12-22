# Echo progress

## 0.4.0 build 7

Project Vault discovers project hierarchies, shows conservative exclusions and archives projects with independently verifiable inventories and manual restore guides. The [verification matrix](PROJECT_VAULT.md) separates source round trips from actual rebuilds. Build 7 rejects plans when a surrounding Git or workspace marker appears after preview.

The original development candidate passed 25 Rust tests on each of ARM64 and translated x86_64, 29 Flutter tests and four Vault layout runs. A separate live bin test is excluded from routine testing. Synthetic APFS checks covered free-space failure, archive creation, extraction, detachment, native recycling of one generated cache and recovery of an ordinary duplicate from a surviving copy. Original-project recycling was withheld where metadata could be lost. The [benchmark report](BENCHMARKS.md) describes the inputs and measurement boundaries.

## Cross-platform packaging

The public repository tracks shared features on main, with per-platform guides and release builds. Windows checks now include junction traversal and restrictions on network-drive recycling. The packaging workflow stages the x64 runtime and checks the installed application on a disposable runner. See [CI](https://github.com/Shashvat2005/Echo/actions) for execution status and [next acceptance milestones](NEXT_SESSION.md) for remaining risks.
