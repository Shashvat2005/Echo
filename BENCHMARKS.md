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
