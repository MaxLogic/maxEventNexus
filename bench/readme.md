# Benchmark Overview

This folder contains Delphi benchmark programs for EventNexus.

## Benchmark prerequisites

From the repository root, initialize the pinned foundation with `git submodule update --init lib/MaxLogicFoundation`. Use Delphi 12 for Windows. The default verification script builds SchedulerCompare, which also needs two MIT-licensed source files. Only the comparison programs use them. The bus and BenchHarness build without either peer.

Create the ignored `reference` directory. Save each linked raw file there under its original filename, without changing line endings. Verify the SHA-256 values with `Get-FileHash reference/*.pas` before building. Keep both upstream license notices with any local copies or distributed comparison binaries.

- [iPub.Rtl.Messaging.pas](https://raw.githubusercontent.com/viniciusfbb/ipub-messaging/505c3603ae035cb311e813fb5adab50660770b07/iPub.Rtl.Messaging.pas) ([MIT](https://github.com/viniciusfbb/ipub-messaging/blob/505c3603ae035cb311e813fb5adab50660770b07/LICENSE)), SHA-256 `17756F7F474F08CBB4F80DA2E1983C32D77FCC5446B142F36BA05FCBAAD53F0A`.
- [NX.Horizon.pas](https://raw.githubusercontent.com/dalijap/nx-horizon/53e6c63028fc637fc282b599bfb1fcc68e1beca3/source/NX.Horizon.pas) ([MIT](https://github.com/dalijap/nx-horizon/blob/53e6c63028fc637fc282b599bfb1fcc68e1beca3/LICENSE.md)), SHA-256 `696485663DB658160CAAB6E2E18DEFFE47C067DDBA33143E6C73D17123BE3F1D`.

## Build

- `./build-delphi.sh bench/SchedulerCompare.dproj -config Release`
- `./build-delphi.sh bench/BenchHarness.dproj -config Release -enforce-diagnostics-policy -diagnostics-policy build/diagnostics-policy.regex`

## Named routing measurements

Build BenchHarness in Delphi 12 Win32 Release. Run `bench\BenchHarness.exe --mode=wildcard-miss --events=2000 --runs=21`. A single producer alternates two paths after one warmup each. One exact receiver must run once per call, every result must be inline and all retained `other.<i>*` wildcards must miss `actual.event.name`. Output gives each batch mean in microseconds per call and the median, nearest-rank p95 and range across batches. These are batch statistics, not individual latency percentiles.

On a Threadripper PRO 3975WX, the same harness against f0d6276 and the single-pass route produced the following results. Each cell gives median / p95 (min to max).

| Prefixes | API | Before | After |
| --- | --- | --- | --- |
| 0 | PostNamed | 1.858 / 1.883 (1.831-1.886) | 1.836 / 1.852 (1.803-1.852) |
| 0 | PostResultNamed | 2.946 / 2.984 (2.911-2.992) | 1.837 / 1.846 (1.815-1.848) |
| 32 | PostNamed | 3.226 / 3.456 (3.207-3.728) | 2.007 / 2.103 (1.949-2.125) |
| 32 | PostResultNamed | 5.686 / 5.736 (5.619-5.873) | 2.004 / 2.030 (1.966-2.033) |
| 256 | PostNamed | 12.539 / 12.990 (12.440-13.417) | 3.033 / 3.050 (3.015-3.051) |
| 256 | PostResultNamed | 24.313 / 24.644 (24.116-24.872) | 3.036 / 3.049 (3.020-3.056) |

At 256 prefixes, delaying result allocation alone reduced the PostResultNamed median to 15.960. Rejecting different initial letters before copying alone reduced it to 13.582. With both changes and one routing pass a repeat measured 24.160 before and 3.049 after. Every prefix begins with a different letter from the posted name. Shared initials still need the prefix comparison and may benefit less. Dense matches and lock contention were not measured.

### First posts to distinct names

Run `bench\BenchHarness.exe --mode=named-cardinality --runs=20`. Each batch uses a fresh bus with a single `item.*` receiver. The harness prepares names before timing, warms each workload once and validates all names, deliveries and totals after timing. The control repeats `item.0`. With the same machine, compiler and units as above, median / p95 batch means in microseconds per post were as follows.

| Posts | Distinct at cdb9273 | Distinct with buckets | Repeated at cdb9273 | Repeated with buckets |
| --- | --- | --- | --- | --- |
| 100 | 3.980 / 4.194 | 3.295 / 3.744 | 1.623 / 1.823 | 1.712 / 1.776 |
| 500 | 8.133 / 8.405 | 3.597 / 3.742 | 1.588 / 1.651 | 1.603 / 1.648 |
| 1500 | 18.636 / 19.010 | 3.867 / 4.043 | 1.580 / 1.692 | 1.580 / 1.649 |

A repeat at 1500 measured 18.781 to 3.863 for distinct names (p95 18.979 to 4.956) and 1.615 to 1.581 for the control. At 100 the small control difference reversed on repeat (1.752 to 1.699).

In separate instrumented builds at 1500 names, time from entry into `PublishMetricNamedTopic` through index assignment fell from 15.602 to 1.190 microseconds per post (median of 20 batches). Summing the previous row count at each resize gave 1,124,250 copied rows before and 34,738 after. The new directory also copies up to 32 bucket references per insertion. The retained Win32 row data is still 12,000 bytes for 1500 two-pointer rows, plus 128 bytes for the directory and up to 32 additional array headers. These are layout costs, excluding strings and allocator overhead. No process memory measurement was made. Names are retained as before, and colliding names still share a linear scan.

### Foundation topic comparison, 29 December 2026

We ran the same two commands above against e9e7303 and ab3d991 with Delphi 12 Win32 Release on the same host. We pinned the producer to logical CPU 30 and alternated builds in the order old, new, new, old. Each cell gives the median and nearest-rank p95 of all batch means in microseconds per post. Both builds passed the harness delivery and statistics checks.

| Workload | Batches per build | Before | Foundation |
| --- | ---: | ---: | ---: |
| PostNamed, exact only | 42 | 1.8354 / 1.9519 | 0.8866 / 0.9453 |
| PostNamed, 256 misses | 42 | 3.0686 / 3.1243 | 2.0598 / 2.1023 |
| PostResultNamed, 256 misses | 42 | 3.0699 / 3.1210 | 2.0686 / 2.1415 |
| 1500 distinct names | 40 | 3.7024 / 3.7633 | 3.2390 / 3.3063 |
| 1500 repeated posts | 40 | 1.5635 / 1.6197 | 1.2002 / 1.2312 |

The input names are ASCII. These figures cover the entire routing change, including metric labels and bucket selection. They do not predict contention or Unicode throughput. The Win32 compiler reported 27,496 more bytes of code and 148,864 more bytes of data for BenchHarness after adding StrUtils. We did not measure resident memory.

## EventNexus workload (`BenchHarness.pas`)

Purpose:

- stress post/dispatch throughput with configurable producers, subscribers, and payload size,
- exercise sticky and coalescing options.
- provide a maintained mailbox benchmark path for raw `ImaxMailbox.TryPost` handoff and mailbox-bound `SubscribeIn<T>` delivery.

Example runs:

```bash
./build-delphi.sh bench/BenchHarness.dproj -config Release -enforce-diagnostics-policy -diagnostics-policy build/diagnostics-policy.regex
./bench/BenchHarness --producers=4 --consumers=4 --events=100000 --payload=256 --sticky --coalesce
./bench/BenchHarness --producers=4 --consumers=1000 --events=20000 --payload=64
./bench/BenchHarness --mode=mailbox-direct --producers=4 --events=50000 --csv=build/analysis/mailbox-direct.csv
./bench/BenchHarness --mode=mailbox-bus --producers=4 --events=50000 --csv=build/analysis/mailbox-bus.csv
```

Implementation note:

- `BenchHarness` now uses the supported Delphi generic bridge contract (`TmaxBus` via `maxBusObj(...)`) rather than unsupported generic-interface calls.

The second scenario is the high-subscriber stress profile used to validate copy-on-write snapshot scaling.

Reported fields:

- `Time ms`
- `Throughput evt/s`
- `Posted/Delivered`

Mailbox benchmark modes:

- `--mode=mailbox-direct`: measures end-to-end raw `ImaxMailbox.TryPost` handoff into one owner-thread mailbox that pumps continuously until all work is drained.
- `--mode=mailbox-bus`: measures end-to-end `SubscribeIn<Integer>(mailbox, ...)` receiver handoff through EventNexus into one owner-thread mailbox that pumps continuously until all work is drained.
- Mailbox benchmark rows can emit CSV through `--csv=<path>` with the contract documented in `docs/benchmarks/benchmark-output-contract.md`.
- Mailbox modes use one receiver mailbox and one receiver thread only, so `--consumers=1` is required.
- Mailbox modes treat `--events` as events per producer, so total work is `producers * events`.

Convenience runner:

```batch
build\run-mailbox-benchmark.bat
```

This writes:

- `build\analysis\mailbox-direct.csv`
- `build\analysis\mailbox-bus.csv`

Specialization trigger criteria:

- treat the portable mailbox as the default baseline for all supported targets
- only consider a specialized mailbox implementation after at least 5 isolated samples per maintained profile
- require at least 25% median throughput improvement on `mailbox-direct`
- require at least 15% median throughput improvement on `mailbox-bus`
- reject any specialization that regresses the other maintained mailbox profile by more than 5% or changes semantics
- current evidence does not justify a specialized mailbox implementation, so the portable mailbox remains the only shipped path

## Scheduler and cross-library comparison (`SchedulerCompare.dpr`)

Compares internal scheduler adapters under equivalent workloads and emits percentile summaries:

- `TmaxRawThreadScheduler`
- `TmaxAsyncScheduler`
- `TmaxTTaskScheduler`

Also emits cross-library rows in the same CSV for:

- `EventNexus(TTask-weak)`
- `EventNexus(TTask-strong)`
- `iPub`
- `EventHorizon`

Key options:

- `--events=<n>`
- `--consumers=<n>`
- `--runs=<n>`
- `--delivery=posting|main|async|background`
- `--metrics-readers=<n>`
- `--metrics-reads=<n>`
- `--skip-schedulers`
- `--framework=all|weak|strong|ipub|eventhorizon`
- `--csv=<path>`

Example:

```batch
bench\SchedulerCompare.exe --events=2000 --consumers=2 --runs=3 --delivery=async --metrics-readers=1 --metrics-reads=5000 --csv=bench\scheduler-summary.csv
```

Default verification smoke:

```batch
bench\SchedulerCompare.exe --events=200 --consumers=1 --runs=1 --delivery=async --metrics-readers=0 --metrics-reads=0 --framework=weak --csv=build\analysis\benchmark-smoke.csv
build\check-benchmark-smoke.bat build\analysis\benchmark-smoke.csv
```

Framework-only async smoke:

```batch
build\run-framework-benchmark-smoke.bat
```

Output contract (clock source, percentile method, CSV schema):

- `docs/benchmarks/benchmark-output-contract.md`

Threshold gate (pass/fail, scheduler rows only):

- `./build/check-benchmark-thresholds.sh bench/scheduler-summary.csv`
- `build\\check-benchmark-thresholds.bat bench\\scheduler-summary.csv`
- Optional second argument overrides threshold config path (default: `bench/scheduler-thresholds.csv`).

Isolated-process framework medians (fresh process per sample):

```bash
./bench/run-framework-isolated.sh --delivery=async --events=2000 --consumers=2 --samples=9 --platform=Win32 --max-inflight=0
```

This runner executes one framework row per process (`--skip-schedulers --framework=<token> --runs=1`) and writes a summary CSV with median `avg_us` and median throughput.

## Legacy cross-framework runner (`CompareBuses.dpr`)

`CompareBuses.dpr` remains as legacy source only. There is no maintained `CompareBuses.dproj`, and the supported comparable output path is `SchedulerCompare.dpr`.

## Notes

- CSV rows include `status` and `error` columns so scheduler-specific failures are visible while still producing one complete report file.
