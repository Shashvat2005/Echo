# Native scan benchmark

Measurements come from the captured runs in `.local/logs/bench1000` through `.local/logs/bench1000000`. The fixture has 4 KiB files, three scan workers, and one duplicate for each five files. The initial pass reads every file. The incremental pass reports all files as cache hits and reads zero file bytes.

| Files | Initial scan ms | Initial enum ms | Initial hash ms | Initial files/s | Initial read bytes | DB bytes after initial / incremental | Incremental scan ms | Incremental files/s | Incremental enum ms | Cancel latency us |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 42 | 12 | 19 | 23,810 | 4,096,000 | 1,155,072 / 1,949,696 | 21 | 47,619 | 9 | 694 |
| 10,000 | 481 | 107 | 319 | 20,790 | 40,960,000 | 10,899,456 / 18,898,944 | 178 | 56,180 | 128 | 428 |
| 100,000 | 9,263 | 1,231 | 6,849 | 10,796 | 409,600,000 | 108,384,256 / 189,075,456 | 2,361 | 42,355 | 1,559 | 595 |
| 500,000 | 85,571 | 12,331 | 63,829 | 5,843 | 2,048,000,000 | 542,748,672 / 946,581,504 | 21,453 | 23,307 | 15,003 | 456 |
| 1,000,000 | 157,719 | 20,788 | 119,731 | 6,340 | 4,096,000,000 | 1,085,186,048 / 1,893,478,400 | 60,040 | 16,656 | 41,223 | 404 |

Throughput is calculated as fixture file count divided by the reported scan `ms`, rounded to the nearest file per second. The diagnostic phase durations are rounded milliseconds from polling status. `DB bytes` are exact byte counts from the benchmark output after each pass. Incremental hits were 1,000, 10,000, 100,000, 500,000, and 1,000,000 respectively.

| Files | Whole process real s | CPU user s | CPU sys s | Maximum RSS bytes | Peak memory footprint bytes |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 0.67 | 0.03 | 0.21 | 12,075,008 | 5,718,520 |
| 10,000 | 2.30 | 0.31 | 2.29 | 26,214,400 | 20,349,432 |
| 100,000 | 28.43 | 3.45 | 23.76 | 55,656,448 | 50,004,496 |
| 500,000 | 191.51 | 20.10 | 134.43 | 50,692,096 | 46,531,088 |
| 1,000,000 | 367.00 | 40.69 | 260.48 | 51,412,992 | 46,137,848 |

Whole process time, CPU, and memory include creating the fixture, both scans, cancellation, and teardown. Maximum RSS and peak memory footprint are the distinct counters printed by the captured system `time` output. Cancellation latency is measured from the cancel request until the scan job returns.

## Limits

These are single captured runs on one machine, with no repetitions or variance estimate. The generated files and duplicate pattern may not represent other workloads. The scan phase timings use status polling, while the full process timing includes fixture work. Incremental results describe the immediate repeat scan of this fixture and are not cold-cache measurements.

## Rerun

Run from the repository root with the Rust toolchain and dependencies available.

```sh
cargo build --release --manifest-path native/Cargo.toml --example bench
for n in 1000 10000 100000 500000 1000000; do
  /usr/bin/time -l native/target/release/examples/bench "$n"
done
```

## Release follow-up
The table above records the 21 Dec 2026 baseline before member paging, cancellation hooks and additional indexes. On 22 Dec the 0.2.1 code repeated the 10,000-file benchmark. The initial scan took 492 ms with 120 ms of enumeration and 296 ms of hashing for 40,960,000 bytes. The scan reused 10,000 hashes in 202 ms on the next pass. The database grew from 12,308,480 to 21,467,136 bytes. Cancellation during enumeration took 558 µs. Process RSS peaked at 28,278,784 bytes. The two single runs do not establish a speedup. The largest fixture has not been repeated with the new schema. The Flutter control test confirms event-loop delivery of pause, resume and cancel, without measuring frame times.

## 0.3 development rerun · 22 Dec 2026

Same host and generator, 4 KiB files, 20% redundant, three workers. Release runs recorded in .local/logs/v3-final-*. Polling starts after the worker enters enumeration to exclude stale status from the previous job. Durations are milliseconds except where marked. Enumeration ends before cache matching, so phase timings have a different boundary from the original table. Save includes the final overview. Totals also include setup and index work between phases.

| Files | Pass | Total | Enumerate | Hash | Group | Save | DB bytes |
|---:|---|---:|---:|---:|---:|---:|---:|
| 10,000 | Initial | 388 | 81 | 227 | 39 | 17 | 12,333,056 |
| 10,000 | Cached | 175 | 82 | 0 | 40 | 7 | 21,491,712 |
| 100,000 | Initial | 6,659 | 1,072 | 4,290 | 909 | 220 | 123,150,336 |
| 100,000 | Cached | 2,578 | 937 | 0 | 1,054 | 122 | 215,793,664 |
| 1,000,000 | Initial | 160,772 | 22,232 | 114,866 | 18,267 | 3,394 | 1,235,836,928 |
| 1,000,000 | Cached | 60,339 | 23,583 | 0 | 23,545 | 3,120 | 2,162,954,240 |

| Files | First / last 30-group page, ms | Cancel, µs | Max RSS bytes | Peak footprint bytes |
|---:|---:|---:|---:|---:|
| 10,000 | 0.988 / 1.027 | 457 | 29,212,672 | 22,856,184 |
| 100,000 | 1.021 / 1.477 | 424 | 55,689,216 | 47,874,552 |
| 1,000,000 | 2.160 / 6.093 | 354 | 53,051,392 | 45,941,240 |

At one million, the initial pass read 4,096,000,000 bytes at about 35.7 MB/s during hashing. It enumerated about 45,000 files/s. The repeat reused 1,000,000 hashes and read zero content bytes. Both pages were validated against 200,000 groups. The first large rerun took 160.974 and 60.959 seconds. Its incremental save timer was invalid and was fixed before the tabulated run. Compared to 157.719 and 60.040 seconds, the second rerun was 1.9% and 0.5% slower. Index growth of about 14% accompanies the folder and member indexes. Grouping and path enumeration dominate warm scans. Avoided redundant metadata reads, reduced buffer allocations for small files, and skipped rewriting unchanged cache entries. No isolated attribution or general speedup is established. Other development tasks ran concurrently. These page timings cover Rust and SQLite, excluding Flutter.

### Desktop scrolling
Run `flutter run --profile -d macos --no-pub -t tool/frame_probe.dart`. This separate entry point renders the real Review widget with an injected read-only set of 30 groups × 100 synthetic entries. A programmed scroll reached 24,000 logical pixels. The profile run reported 45 FrameTiming samples. Median build and raster were 0.277 and 1.276 ms. The 95th percentiles were 1.307 and 2.941 ms. macOS failed to foreground the window, so the sample is sparse. This does not establish sustained refresh rate, perceived smoothness or simultaneous scanner throughput.

## 0.3.0 packaged media and folders

The following single runs used the mounted final ARM64 library on the same Mac. Run `ECHO_BENCH=1 tool/verify_macos.sh`. The image fixtures use 24 simple generated PNG patterns at 1200×800 and 600×400. Scanning all 48 with image similarity took 52 ms initially and 3 ms on repeat. The first preview including edge measurement took 5.7 ms and 5.3 ms. Real photos, large HEIC files and difficult negatives need separate coverage.

The folder fixture contains 20,000 tiny source files and 10,000 renamed matches in the destination. It compares both trees and plans 10,000 copies without executing them. RSS includes the interpreter, fixture creation and teardown.

| Implementation | Compare | Merge preview | Last filtered page, compare / merge | Peak RSS |
|---|---:|---:|---:|---:|
| In-memory inventories and copy list | 1.551 s | 3.778 s | 1.14 / 1.54 ms | 58,523,648 bytes |
| SQLite inventories and copy plan, first candidate | 1.493 s | 3.395 s | 1.11 / 1.31 ms | 48,201,728 bytes |
| Final 0.3.0 DMG | 1.900 s | 3.486 s | 1.12 / 1.26 ms | 43,024,384 bytes |

Peak RSS fell by about 26% between the first and final measurements. Comparison time varied from 1.493 to 1.900 s with the same native algorithm. Disk-backed indexing trades temporary disk space and database writes for bounded memory. These runs do not establish a consistent timing improvement. The million-file run above measured the 0.3 scan implementation before later profile, media and folder changes. It did not measure a million-file recursive merge.

## Project Vault · 0.4.0

Generated runs on an Apple M2 Pro with 16 GB memory, local APFS and the ARM64 release core from 12d2c30. [Reproduction](docs/RELEASE.md) uses the [Python harness](tool/vault_bench.py). Times are single observations with ordinary filesystem caches. RSS includes Python, fixture creation and Rust. The processing rate divides retained MiB by creation time including verification and source rechecks. Discovery and size calculation form one native call.

| Measured quantity | Mixed project | ZIP64 boundary |
|---|---:|---:|
| Files | 3,003 | 2 |
| Logical input bytes | 50,564,134 | 4,294,967,324 |
| Excluded bytes | 12,993,390 | 0 |
| Verified ZIP bytes | 16,367,339 | 4,175,975 |
| Logical difference | 34,196,795 (67.63%) | 4,290,791,349 |
| Discover and measure | 0.0500 s | 0.0039 s |
| Plan with checksums | 0.2371 s | 3.1817 s |
| Create, verify and recheck | 0.6175 s | 10.6942 s |
| Effective retained throughput | 58.02 MiB/s | 383.01 MiB/s |
| Standalone verification | 0.0639 s | 2.5634 s |
| Verify and restore | 0.5624 s | 7.2544 s |
| Peak process RSS | 71,794,688 bytes | 20,709,376 bytes |

The mixed input included 500 Python modules and their real compiler caches, 1,000 synthetic package directories with two files each, two manifests and a random 12 MiB media payload. All 500 generated bytecode files were omitted. Dependencies remained. The difference includes compression. Originals stayed, so no physical disk space was reclaimed. The ZIP64 input contains a sparse zero-filled file one byte over 4 GiB. It tests interoperability and expansion, not a typical compression ratio.

In a separate local release-core run of the same generator, verification and restore took 11.1171 s with a full device cache flush per file. It took 0.5252 s after retaining fsync per file and using a single final device cache barrier. The inputs vary slightly across runs. These timings do not establish power-loss behavior.

The profile scroll probe used 3,000 in-memory project rows and a five-second, 24,000 logical pixel scroll. Across 638 measured frames, build median and p95 were 0.526 and 0.880 ms. Raster median and p95 were 0.360 and 0.536 ms. Reproduce with `flutter run --profile -d macos -t tool/frame_probe.dart --dart-define=ECHO_VAULT_PROBE=true`. This isolates inventory scrolling from concurrent storage work.

An ordinary 10,000-file duplicate run measured 428 ms initial, 185 ms incremental, 10,000 cache hits, zero warm file bytes and 306 µs to cancel. The historical 10,000-file row was 481 and 178 ms. A single pair of runs cannot establish a sustained speed change.

## Echo 0.4.0 build 7 · 4590cb4

Same machine, generators and measurement boundaries as above. The ARM64 library came from the verified release app. Each timing is one observation. The ZIP64 run exercises the file-size boundary using sparse zeros, so its compression rate is unrepresentative.

| Measurement | Mixed project, 3,003 files | ZIP64, 2 files |
|---|---:|---:|
| Discover and measure | 53.4 ms | 3.3 ms |
| Checksum and plan | 207.2 ms | 2.9724 s |
| Write, verify and recheck | 612.2 ms | 9.2702 s |
| Effective retained throughput | 58.53 MiB/s | 441.85 MiB/s |
| Verify independently | 65.4 ms | 2.4982 s |
| Verify and restore | 565.4 ms | 8.0356 s |
| Peak process RSS | 65,683,456 bytes | 20,004,864 bytes |

The mixed project occupied 50,564,134 logical bytes. Echo excluded 12,993,390 bytes of generated Python caches and kept all 1,000 package directories. The verified ZIP occupied 16,367,119 bytes. Exclusions and compression reduced the stored representation by **34,197,015 bytes (67.63%)**. All originals remained in place. Physical space reclaimed was zero. The ZIP64 fixture restored 4,294,967,324 bytes from a 4,175,975-byte archive.

[Exhaustive folder review](tool/folder_exhaustive.py) returned 1,872 pairs across six depth and scope combinations. All matched an independent multiset comparison. With 1,000 folders sharing one payload, the first page including index construction took 4.511 ms. The next and previous pages took 0.809 and 0.820 ms. That larger test did not enumerate all pairs. The [48 PNG scan](tool/image_bench.py) took 58 ms initially and 3 ms on repeat. The first preview took 8.3 and 7.0 ms respectively. The earlier profile-mode scroll and ordinary scan measurements above remain separate.

## 0.4.1 build 8 · Windows scan investigation

Build 7 uses the release Rust DLL through Dart FFI. Flutter calls the engine from an isolate and polls status every 200 ms. There is no Dart scanner fallback. The only sleep in the scan loop is a 40 ms wait while paused. The displayed count represents accepted independent files after insertion into the index.

### Where time went

On macOS the metadata already includes the device, inode and link count. On Windows, Build 7 repeated a path query and requested data access to get file identity. Build 8 reuses the Windows enumeration record and opens a no-follow handle for attributes alone. It verifies the record against the handle. Full content checks on duplicate candidates and safety checks before cleanup remain in place.

This change alone was insufficient. In the [initial 100,000-file experiment](https://github.com/Shashvat2005/Echo/actions/runs/51549544067), standalone discovery took 2.22 s, compared with 37.46 s with the database. The first seven scans matched before the eighth timed out. Build 7 and the metadata trial needed 159.82 and 166.76 s for cold exact scanning. Storage and hashing had to be measured separately.

On Windows the final candidate prepares the insert and update statements once and batches up to 16,384 SQLite rows per transaction. Work for hashing still arrives in groups of at most 256 files. The scan connection uses a 64 MiB SQLite cache budget and checkpoints the write-ahead log less often. Synchronous writes remain FULL. Interrupted scan transactions roll back before the terminal status is recorded. File operations and the recovery journal retain their original safeguards.

### Reproduce

Run [Windows scan measurements](.github/workflows/scan-profile.yml) from main. Select 10,000 or 100,000 files. The workflow checks the public Build 7 installer against a pinned digest, installs it on an ephemeral runner and compares its DLL with the current release engine. [ScanFixture](tool/ScanFixture.cs) generates a flat directory, nested source paths, varying sizes, repeated content and small PNGs on local NTFS. Both media options are on for advanced runs. The fixture lacks a video decoding workload. Rust tests separately cover junctions, long paths, hard links and an offline placeholder. Network outages and access-denied performance were not benchmarked.

Cold means a fresh Echo index. Warm means a second scan using the existing index. OS file caches remain active. The current engine runs first. Build 7 phase transitions are sampled every 50 ms and a short stage may be missed. Build 8 records stage durations internally. The standalone probe runs the same traversal without Flutter, SQLite or hashing, using a set for identity deduplication. Peak memory includes the Python host and is cumulative within one process.

### Native Windows measurements

Windows Server 2022 x64, one run per configuration, three hash workers. Times include database initialization, scanning and result aggregation through the DLL. The [10,000-file](https://github.com/Shashvat2005/Echo/actions/runs/51585866397) and [100,000-file](https://github.com/Shashvat2005/Echo/actions/runs/51585866042) comparisons passed. Each size used a separate runner.

| Files | Scan | Build 7 | Build 8 | Speedup |
| ---: | --- | ---: | ---: | ---: |
| 10,000 | Exact cold | 2.693 s | 1.054 s | 2.56× |
| 10,000 | Exact warm | 1.792 s | 1.166 s | 1.54× |
| 10,000 | Advanced cold | 2.752 s | 1.143 s | 2.41× |
| 10,000 | Advanced warm | 2.097 s | 0.716 s | 2.93× |
| 100,000 | Exact cold | 158.806 s | 26.551 s | 5.98× |
| 100,000 | Exact warm | 69.060 s | 19.193 s | 3.60× |
| 100,000 | Advanced cold | 162.840 s | 28.112 s | 5.79× |
| 100,000 | Advanced warm | 71.756 s | 20.690 s | 3.47× |

Both versions found two groups, 2,018 duplicate files at 10,000 and 20,198 at 100,000. No files were skipped. Warm scans reused 9,071 and 100,000 hashes, respectively, and read zero bytes for hashing.

At 100,000 files the Win32 baseline took 178 ms. Standalone Rust discovery took 2.25 s. Cold exact discovery with indexing improved from approximately 37.58 s (2,661 files/s) to 4.00 s (24,994 files/s). The new engine spent 2.02 s collecting metadata, 0.95 s inserting rows and 0.52 s committing discovery. The hashing stage including database work fell from approximately 109 to 15.27 s for 164,971,552 bytes, about 1.44 to 10.31 MiB/s. Build 8 spent 13.75 s checking and reading candidates and hashing them, 0.49 s updating rows and 0.97 s committing hash updates.

The 100,000-file cold exact run consumed 37.33 versus 34.53 CPU seconds, or 0.24 versus 1.30 average cores. Process peak working set grew from 50.2 to 108.7 MiB. At 10,000 files, Build 8 took 1.32, 1.05 and 0.89 seconds with one, three and six hash workers. These single observations do not justify changing the default for all storage devices. The measurements support database write overhead as a bottleneck. The larger page cache, transaction sizes and checkpoint interval were tested together.

### Installed app and Parallels

On a [fresh Windows Server 2022 runner](https://github.com/Shashvat2005/Echo/actions/runs/51585866386), direct Win32 enumeration took 15.84 ms. Through the installed Flutter app and release DLL, discovery without SQLite took 198 ms. Complete exact and advanced scans took 1,397 and 1,403 ms. Both returned two groups from 10,000 files. The installed bytes matched the release bundle. Start-up, reinstall, uninstall and database preservation passed.

A Windows 11 ARM64 Parallels guest ran the same x64 application bundle under emulation on local NTFS. A fresh test profile was used for each application run. The existing personal profile was not used. The times below start in Flutter after the first frame.

| Files | FFI discovery | Exact total | Discovery within exact | Advanced total | Discovery within advanced |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 1.62 s | 7.18 s | 1.06 s | 3.13 s | 1.30 s |
| 100,000 | 9.98 s | 75.43 s | 7.55 s | 33.23 s | 8.43 s |

The VM's ordinary enumeration took 230 ms at 10,000 files. The original standalone Rust traversal spent 4.36 of 4.84 s in metadata. The final exact scan at 100,000 spent 4.64 s on metadata, 1.42 s inserting rows and 0.66 s committing discovery. Seven hash commits took 1.97 s. File checking, reading and hashing took 57.67 s. Every file in that fixture had a size match. Ambient load and filesystem cache affected these runs substantially. The faster advanced result does not show that enabling analysis makes scans faster.

### macOS checks

On an M2 Pro the original packaged engine and the final release library scanned the same APFS tree four times per version, reversing order for the second pair. Each cold run used a new database. These medians include storage variation and concurrent machine activity.

| Files | Workload | Build 7 cold / warm | Build 8 cold / warm |
| ---: | --- | ---: | ---: |
| 10,000 | Exact | 406.5 / 213 ms | 402 / 228.5 ms |
| 10,000 | Advanced | 373.5 / 217.5 ms | 382.5 / 214 ms |
| 100,000 | Exact | 10.31 / 4.49 s | 11.42 / 5.37 s |
| 100,000 | Advanced | 10.83 / 5.18 s | 12.47 / 5.41 s |

The 100,000-file medians were slower on macOS. Exact cold trials ranged from 9.78 to 22.76 s for Build 7 and 9.77 to 15.75 s for Build 8. Scope, group counts, duplicate counts and skips matched throughout.

The release recheck used the actual universal Build 8 DMG and the packaged Build 7 engine in 7–8–8–7 order. Cold exact times were 12.12 and 9.64 s for Build 7, 9.92 and 10.00 s for Build 8. Cold advanced times were 10.00 and 9.99 s for Build 7, 10.56 and 10.55 s for Build 8. All 16 cold and warm scans reported 100,000 files, 20,198 duplicates and zero skips. These short trials do not establish a macOS speedup.

The reported 10 files/s remains unexplained. Copy live and completed scan diagnostics on the affected laptop using the same local folder. Root entries are anonymous, in normalized traversal order. Open latency is included in metadata time. Slow metadata and enumeration calls use a 50 ms threshold. Review the active stage, storage latency, access failures and commit timing before attributing a cause.
