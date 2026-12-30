# EventNexus benchmarks

Use [BenchHarness](BenchHarness.pas) to measure named routing, posting and mailboxes. Use [SchedulerCompare](SchedulerCompare.dpr) to compare schedulers or run the same workload against other event buses. Run the commands from the repository root.

## Benchmark prerequisites

From the repository root, initialize the pinned foundation with `git submodule update --init lib/MaxLogicFoundation`. Use Delphi 12 for Windows. The default verification script builds SchedulerCompare, which also needs two MIT-licensed source files. You can build the bus and BenchHarness without them.

Create the ignored `reference` directory. Save each linked raw file there under its original filename, without changing line endings. Verify the SHA-256 values with `Get-FileHash reference/*.pas` before building. Keep both upstream license notices with any local copies or distributed comparison binaries.

- [iPub.Rtl.Messaging.pas](https://raw.githubusercontent.com/viniciusfbb/ipub-messaging/505c3603ae035cb311e813fb5adab50660770b07/iPub.Rtl.Messaging.pas) ([MIT](https://github.com/viniciusfbb/ipub-messaging/blob/505c3603ae035cb311e813fb5adab50660770b07/LICENSE)), SHA-256 `17756F7F474F08CBB4F80DA2E1983C32D77FCC5446B142F36BA05FCBAAD53F0A`.
- [NX.Horizon.pas](https://raw.githubusercontent.com/dalijap/nx-horizon/53e6c63028fc637fc282b599bfb1fcc68e1beca3/source/NX.Horizon.pas) ([MIT](https://github.com/dalijap/nx-horizon/blob/53e6c63028fc637fc282b599bfb1fcc68e1beca3/LICENSE.md)), SHA-256 `696485663DB658160CAAB6E2E18DEFFE47C067DDBA33143E6C73D17123BE3F1D`.

## Build

```bat
.\build-delphi.bat bench\BenchHarness.dproj -config Release -platform Win32
.\build-delphi.bat bench\SchedulerCompare.dproj -config Release -platform Win32
.\build-delphi.bat bench\DispatchCost.dproj -config Release -platform Win32
```

From WSL, use `bash ./build-delphi.sh bench/BenchHarness.dproj -config Release -platform Win32` or substitute `bench/SchedulerCompare.dproj`. Both commands build Windows executables.

If you're comparing memory managers, keep the compiler, target, workload and allocator settings with your results. For a Windows build with [FastMM5](https://github.com/pleriche/FastMM5), put `FastMM5` first in the program's `uses` clause and check its licensing terms. The numbers below don't establish a performance advantage for any allocator.

## Named routing measurements

Build BenchHarness in Delphi 12 Win32 Release. Run `bench\BenchHarness.exe --mode=wildcard-miss --events=2000 --runs=21`. A single producer alternates two paths after one warmup each. One exact receiver must run once per call, every result must be inline and all retained `other.<i>*` wildcards must miss `actual.event.name`. The harness reports each batch mean in microseconds per call, then the median, nearest-rank p95 and range of those means. Individual posts can take longer.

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

## Posting and mailbox workloads

`BenchHarness` takes `--events` per producer. The first command below posts 400,000 values. The second runs with 1,000 subscribers to measure the cost of dispatching one value to many receivers.

```bat
bench\BenchHarness.exe --producers=4 --consumers=4 --events=100000 --payload=256 --sticky --coalesce
bench\BenchHarness.exe --producers=4 --consumers=1000 --events=20000 --payload=64
```

Read `Posted` and `Delivered` together. Throughput counts handler deliveries per second. With `--coalesce`, every payload uses the same key and the harness reads the counters as soon as the producers finish. A deferred flush can still be pending.

To measure a receiver that drains its own mailbox, run `build\run-mailbox-benchmark.bat`. The script replaces two reports in `build\analysis`.

| Report | What the producers call |
| --- | --- |
| `mailbox-direct.csv` | `ImaxMailbox.TryPost` |
| `mailbox-bus.csv` | `Post<Integer>` through a bus with a `SubscribeIn<Integer>` receiver |

Both modes use one receiver thread and one mailbox. The timer includes draining the queue. See the [mailbox CSV fields and acceptance criteria](../docs/benchmarks/benchmark-output-contract.md#mailbox-results) before comparing the results.

## Dispatch cost

Use [DispatchCost](DispatchCost.dpr) to compare what the frameworks themselves cost. It needs the [comparison sources](#benchmark-prerequisites). The handler only adds up event IDs and the program checks the total of every receiver. See the [measured results](../docs/benchmarks/dispatch-cost.md).

```bat
bench\DispatchCost.exe --framework=weak --delivery=posting --subscribers=4 --events=100000 --runs=21
bench\DispatchCost.exe --framework=ipub --delivery=async --subscribers=4 --events=2000 --gap=30 --runs=5
```

- `--framework` accepts `weak`, `strong`, `maxasync` and `parallel` for EventNexus, `ipub` or `horizon`. All but `maxasync` use the TTask scheduler. `parallel` subscribes with `TmaxDelivery.Parallel` and needs `--delivery=async`.
- `--delivery=posting` prints nanoseconds per post, once with a reused event and once with a new event per post.
- `--delivery=async` prints the batch time, the publisher's share and delivery percentiles in microseconds. `--gap` sets the microseconds between posts. A publisher that falls behind catches up, so each framework receives the same load. `--work` keeps every handler busy for that many microseconds.
- One warmup batch runs first. Each output value is the median of the `--runs` batches that follow.

To repeat the published run, put the Release builds in `Win32` and `Win64` subfolders of one folder and call `python docs/benchmarks/sample_dispatch.py <folder> <output.csv> 5 0x3c3c00`. The last argument is a CPU affinity mask. Choose eight logical CPUs that exist on your machine.

## Scheduler and framework comparisons

`SchedulerCompare` runs three EventNexus schedulers, then compares the TTask-backed weak and strong subscriptions with iPub and NX Horizon. The comparison covers basic subscription and posting. See the [29 December throughput, latency and memory measurements](../docs/benchmarks/framework-comparison-current.md) for one and four subscribers. The [async profile](../docs/benchmarks/async-profile.md) breaks down queueing and worker costs on Win64. For the original measurements and retry counts, see the [March 2026 results](../docs/benchmarks/framework-comparison-2026-03-21.md).

Start with a synchronous run to check the setup.

```bat
bench\SchedulerCompare.exe --events=2000 --consumers=2 --runs=3 --delivery=posting --metrics-readers=1 --metrics-reads=5000 --csv=bench\posting.csv
```

Expect exit code 0 and seven rows with `status=ok`. If a target fails, `SchedulerCompare` records the error, runs the remaining targets and exits with code 1. The failed row has zeroes in every measurement column. See the [output contract](../docs/benchmarks/benchmark-output-contract.md) for units and a PowerShell check.

- `--delivery` accepts `posting`, `main`, `async` or `background`. In modes other than `posting`, maxAsync and each framework run once per process even if you request more runs. Check the `runs` column before interpreting percentiles.
- `--metrics-readers` and `--metrics-reads` add concurrent metric reads to scheduler runs only. The latter limits reads per reader. Zero lets each reader run until the workload finishes.
- `--queue-max-depth` sets the typed topic's queue limit. `--max-inflight` throttles outstanding deliveries in non-posting modes. Zero removes the throttle. The framework comparison caps positive limits at 64.
- `--skip-schedulers` runs only the framework comparison. Use `--framework=all|weak|strong|ipub|eventhorizon` to select its rows.

### Isolated runs

For independent measurements, use WSL to launch a fresh Windows process for each sample. Build the intended platform first. The `--platform` option helps the script find the executable and label the report. It doesn't compile the project or check the binary's architecture.

```bash
bash bench/run-framework-isolated.sh --delivery=posting --events=2000 --consumers=2 --samples=3 --platform=Win32 --max-inflight=0
```

The script runs one framework per process with `--runs=1`. Each attempt has a 30-second timeout. The default attempt budget is the requested sample count plus two per framework. Check `successful_samples` and `attempts` alongside the median run time and throughput. Use `--exe` for a repository-relative executable path and `--out` to choose the summary file.

For an async comparison, change `--delivery=posting` to `--delivery=async`. Add `--max-attempts=3` to require all three samples to pass on the first try. Check the script's exit code before reading the summary. If a framework falls short, the script exits with code 1 and an older summary may still be on disk.

### Smoke and threshold checks

The integrated Windows build checks a small async workload for all three schedulers and the weak EventNexus framework row, then checks the framework row separately. Run these commands to repeat the checks after building `SchedulerCompare`.

```bat
if not exist build\analysis mkdir build\analysis
bench\SchedulerCompare.exe --events=200 --consumers=1 --runs=1 --delivery=async --metrics-readers=0 --metrics-reads=0 --framework=weak --csv=build\analysis\benchmark-smoke.csv
build\check-benchmark-smoke.bat build\analysis\benchmark-smoke.csv
build\run-framework-benchmark-smoke.bat
```

The smoke checks verify that the expected rows completed. Performance thresholds are a separate check. The [supplied thresholds](scheduler-thresholds.csv) cover async scheduler rows only. If you saved your async workload as `bench/async.csv`, run `build\check-benchmark-thresholds.bat bench\async.csv` or `bash build/check-benchmark-thresholds.sh bench/async.csv` in WSL. Pass a second filename to use your own thresholds. Match the event count, subscriber count and machine to your baseline before drawing conclusions from elapsed time.

`CompareBuses.dpr` is historical source. Use `SchedulerCompare.dproj` for new comparisons.
