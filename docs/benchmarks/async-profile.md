# Why async delivery slowed down on a single busy topic

This profile describes the version that scheduled every callback separately. Async bursts now run on one worker per topic. See the [current results](dispatch-cost.md).

We pinned the Win64 process to eight logical CPUs, but Delphi still reported 64 processors. The old private TTask pool started 64 workers on those eight CPUs. Starting with two reduced median p95 delivery latency by **34%** in both subscription modes. For 2,000 posts to four subscribers, weak went from 80.4 to 53.0 ms and strong from 88.5 to 58.0 ms. The [earlier comparison](framework-comparison-current.md) measured 87.7 and 91.6 ms on the old pool. Both are within the ranges we saw when we repeated it. We did not test an unpinned process or a host with only eight logical CPUs.

The bus delivers deferred callbacks for a typed topic in sequence. By the time the weak publisher finished, about 7,500 of 8,000 callbacks still hadn't entered their handler. Most of the delay for a late event came **before** the bus submitted that callback to TTask. Waiting for one worker took microseconds, but each handoff delayed everything behind it.

In a separate five-run pilot with the same affinity and stage instrumentation, the Delphi default of 16 workers already brought weak p95 down from 95.5 to 64.5 ms. Two workers brought it to 52.5 ms. Warming the pool removed most of the first start's 2 ms cost, yet uncapped p95 stayed high. In the cold weak trace, the cumulative time from submission to worker entry fell from 71.2 to 45.0 ms with a smaller pool. Worker changes fell from 4,629 to 2,709. The measured handler bodies took about 1 ms in total. The trace cannot separate RTL scheduling from OS wakeup time.

We kept the private pool, its upper limit and the existing per-subscriber handoff. Delphi can grow the pool when independent work arrives. A burst across many unrelated topics may pay for that growth later. The minimum also affects throttling. At 95% or higher average CPU usage, Delphi 12 can pause a worker for 600 ms and may retire it when more than twice the minimum are active. On this host that threshold fell from 128 to four, so sustained CPU-bound work may see less parallelism. These measurements cover a single topic with minimal handler work. They say nothing about the default maxAsync scheduler.

## Batch time and delivery latency

Each cell gives the median of five processes. Parentheses show the full range. The batch column uses the uninstrumented executable. Latency uses a separate build that timestamps each post and handler entry, then computes nearest-rank percentiles. All times here are milliseconds. `base` requested 64 workers and `small` requests two.

Cap 0 allows unlimited outstanding deliveries. With cap 64, the publisher checks the count and calls `Sleep(1)` when the limit is reached. Delivery p95 fell below 1 ms but batch time rose to about 1.85 seconds. In the stage traces more than 1.7 seconds passed between finishing work and starting the next post. The cap illustrates the cost of this polling strategy. It is not a bus setting. Both stock measurements also include any final drain poll, which can add a timer tick. We did not measure Windows timer resolution.

| Receiver | Cap | Build | Batch ms | Delivery p95 ms | Delivery p99 ms |
| --- | ---: | --- | ---: | ---: | ---: |
| weak | 0 | base | 100.837 (66.342-113.997) | 80.358 (65.200-121.259) | 81.142 |
| weak | 0 | small | 72.266 (69.163-74.198) | 52.995 (49.215-59.743) | 55.251 |
| strong | 0 | base | 88.983 (79.784-183.602) | 88.472 (69.374-110.214) | 89.710 |
| strong | 0 | small | 69.429 (66.593-79.802) | 57.966 (51.623-70.494) | 60.404 |
| weak | 64 | base | 1858.096 (1853.017-1864.268) | 0.838 (0.824-0.898) | 0.911 |
| weak | 64 | small | 1854.177 (1820.374-1856.413) | 0.584 (0.511-0.621) | 0.648 |
| strong | 64 | base | 1859.639 (1834.148-1902.040) | 0.843 (0.833-0.852) | 0.914 |
| strong | 64 | small | 1849.782 (1846.580-1861.271) | 0.583 (0.554-0.634) | 0.640 |

## Where the time went

These are medians from the instrumented build, in milliseconds. Each row represents five runs. The publisher and workers overlap. Do not add publisher time to the dispatch span.

| Receiver | Cap | Build | Pool | Publish | Dispatch span | First start | All starts | Handler | Next subscriber | Next event | No post yet |
| --- | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| weak | 0 | base | cold | 8.31 | 92.59 | 2.05 | 71.19 | 1.20 | 8.16 | 3.96 | 0.00 |
| weak | 0 | base | warm | 5.29 | 96.81 | 0.02 | 69.70 | 1.90 | 10.36 | 4.54 | 0.00 |
| weak | 0 | small | cold | 4.65 | 59.79 | 0.21 | 45.02 | 0.97 | 5.15 | 2.73 | 0.00 |
| weak | 0 | small | warm | 4.65 | 65.17 | 0.02 | 49.37 | 1.54 | 5.45 | 2.85 | 0.00 |
| strong | 0 | base | cold | 7.46 | 111.37 | 1.91 | 85.67 | 1.22 | 8.81 | 4.25 | 0.00 |
| strong | 0 | base | warm | 5.20 | 101.24 | 0.04 | 73.71 | 1.95 | 10.30 | 4.73 | 0.00 |
| strong | 0 | small | cold | 4.53 | 65.57 | 0.19 | 50.33 | 1.12 | 5.46 | 2.89 | 0.00 |
| strong | 0 | small | warm | 4.51 | 66.39 | 0.03 | 50.01 | 1.73 | 5.49 | 2.88 | 0.00 |
| weak | 64 | base | cold | 1852.81 | 1852.97 | 2.04 | 85.16 | 1.81 | 11.78 | 5.78 | 1737.93 |
| weak | 64 | base | warm | 1848.81 | 1849.35 | 0.03 | 80.35 | 2.13 | 11.43 | 5.80 | 1738.20 |
| weak | 64 | small | cold | 1846.17 | 1846.75 | 0.21 | 53.79 | 1.24 | 6.17 | 3.77 | 1766.59 |
| weak | 64 | small | warm | 1844.74 | 1845.03 | 0.02 | 55.10 | 1.68 | 6.86 | 3.96 | 1769.59 |
| strong | 64 | base | cold | 1841.81 | 1842.22 | 1.90 | 83.02 | 1.63 | 11.53 | 5.44 | 1731.31 |
| strong | 64 | base | warm | 1845.49 | 1846.20 | 0.03 | 79.51 | 2.06 | 11.25 | 5.44 | 1737.30 |
| strong | 64 | small | cold | 1841.14 | 1841.62 | 0.19 | 55.08 | 1.23 | 6.23 | 3.64 | 1760.20 |
| strong | 64 | small | warm | 1837.13 | 1837.47 | 0.03 | 53.60 | 1.73 | 6.52 | 3.61 | 1765.88 |

### Backlog and worker pressure

| Receiver | Cap | Build | Pool | Pre-submit p95 ms | Post to handler p95 ms | Submit to start p95 µs | Workers | Idle | Thread changes | Pending at end of posting |
| --- | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| weak | 0 | base | cold | 79.872 | 79.880 | 12.100 | 64 | 49 | 4629 | 7507 |
| weak | 0 | base | warm | 87.089 | 87.094 | 18.600 | 64 | 59 | 5425 | 7616 |
| weak | 0 | small | cold | 52.385 | 52.389 | 8.600 | 3 | 2 | 2709 | 7523 |
| weak | 0 | small | warm | 57.447 | 57.456 | 9.500 | 5 | 4 | 2700 | 7415 |
| strong | 0 | base | cold | 100.541 | 100.562 | 12.300 | 64 | 45 | 4964 | 7592 |
| strong | 0 | base | warm | 91.353 | 91.359 | 19.200 | 64 | 59 | 5504 | 7618 |
| strong | 0 | small | cold | 58.093 | 58.098 | 9.300 | 5 | 4 | 2778 | 7553 |
| strong | 0 | small | warm | 59.066 | 59.074 | 9.400 | 5 | 4 | 2704 | 7535 |
| weak | 64 | base | cold | 0.861 | 0.872 | 21.800 | 65 | 62 | 5222 | 39 |
| weak | 64 | base | warm | 0.845 | 0.857 | 21.100 | 66 | 62 | 5397 | 47 |
| weak | 64 | small | cold | 0.542 | 0.549 | 11.400 | 5 | 2 | 2886 | 32 |
| weak | 64 | small | warm | 0.588 | 0.596 | 11.700 | 7 | 5 | 2579 | 35 |
| strong | 64 | base | cold | 0.833 | 0.843 | 21.400 | 65 | 62 | 5409 | 50 |
| strong | 64 | base | warm | 0.827 | 0.838 | 21.500 | 65 | 62 | 5260 | 51 |
| strong | 64 | small | cold | 0.552 | 0.560 | 11.600 | 5 | 2 | 2850 | 47 |
| strong | 64 | small | warm | 0.582 | 0.590 | 11.600 | 10 | 7 | 2435 | 48 |

## Measurement boundaries

The [raw samples](async-samples.csv) contain all 160 successful processes. Five rounds covered two builds, two subscription modes, two limits and four executable conditions (stock, latency, cold stages, warm stages). Each stage run checked the event ID and subscriber index of all 8,000 callbacks in order. The driver also checked that no subsequent task was submitted before the previous handler reached its completion timestamp. Logging and sorting followed the run.

- **Publish** measures the posting loop including allocation, submission and any cap waits. **Dispatch span** runs from the first submission to the last handler's completion timestamp. It excludes the final drain poll.
- **Pre-submit** starts immediately before the post and ends just before the subscriber's `TTask.Run`. It includes routing and waiting behind earlier deliveries. **All starts** sums the intervals from there to the first timestamp in each task, including submission overhead. **First start** is part of that sum.
- **Handler** covers entry to the shared handler through its locked accounting, before the completion signal and unlock. **Next subscriber** sums the gaps from that timestamp to the next submission within each event. **Next event** measures the same gap across events, starting no earlier than the next post. **No post yet** accounts for time when the next event had yet to be posted.
- In every trace the dispatch span equals all starts, worker entry to handler entry (`entry_ms`), handler work, both kinds of handoff and time without a post. The driver checks this in ticks. Medians need not add up. The stages include instrumentation overhead, so use the latency-only build to judge the improvement.
- **Workers** is the largest pool size sampled at worker entry in a run. **Idle** is the median idle count there. The RTL reports approximate snapshots. Its global queue count was zero at those instants, which misses local queues and work still held by the bus. **Thread changes** counts adjacent deliveries with different worker IDs. **Pending** counts handler entries after the last post returned.
- A cold run starts with a new scheduler. A warm run executes one job on that same pool and waits 100 ms before setup continues. Both use a fresh bus and subscriptions. We ran on a shared Threadripper PRO 3975WX, Delphi 12 compiler 36.0, using the earlier comparison's affinity mask `0x3c3c00` (eight logical CPUs). Other workloads and Windows scheduling can affect these results.

## Replay

Use Delphi 12 Release on Windows with the [pinned Foundation and benchmark sources](../../bench/readme.md#benchmark-prerequisites). We used MaxLogicFoundation `a9451d1`, iPub `505c3603` and NX Horizon `53e6c630`. Keep the [driver](profile_async.py), [latency patch](latency.patch) and [stage patch](async-stages.patch) together outside the two disposable source trees. The patches instrument the harness and scheduler for this one-topic, one-run experiment only.

Build from each clean tree in turn. Use `947d354d356b4f3b06828fb24c5575e65fc64a5a` with `$name = 'base'`, then the revision containing this report with `$name = 'small'`. The scripts below assume PowerShell 7. Start each build at the corresponding checkout root. Use the same empty output directory for both sets of executables.

```powershell
$report = 'C:\path\to\docs\benchmarks'
$output = 'C:\path\to\measurements'
[void][IO.Directory]::CreateDirectory("$output/bench")
foreach ($suffix in '', '-lat', '-stage') {
    if ($suffix) {
        $patch = if ($suffix -eq '-lat') { 'latency.patch' } else { 'async-stages.patch' }
        git apply "$report/$patch"
        if ($LASTEXITCODE) { throw 'Patch failed' }
    }
    $env:DCC_DcuOutput = [IO.Directory]::CreateDirectory("out/$name$suffix").FullName
    .\build-delphi.bat bench\SchedulerCompare.dproj -config Release -platform Win64
    if ($LASTEXITCODE) { throw 'Build failed' }
    Copy-Item bench/SchedulerCompare.exe "$output/bench/$name$suffix.exe"
}
```

From the output directory run `python -B "$report/profile_async.py" samples.csv 5 base small` with 64-bit CPython 3.13. The driver shuffles the conditions and build order with seed 1205. It fails on an unsuccessful process, a missing or inconsistent row, out-of-order stage samples or a failed timing identity. It refuses to overwrite an existing CSV. Choose an available processor mask if the recorded one is unsuitable, and report it alongside new results.

To check one uninstrumented run in isolation, use the following command. Substitute `strong` or `64` to change the subscription or limit.

```bat
bench\small.exe --skip-schedulers --framework=weak --events=2000 --consumers=4 --runs=1 --delivery=async --max-inflight=0 --csv=weak.csv
```
