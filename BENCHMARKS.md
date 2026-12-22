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
