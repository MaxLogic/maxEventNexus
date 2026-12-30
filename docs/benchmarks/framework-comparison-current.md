# Framework comparison, 29 December 2026

These measurements predate the faster dispatch path and shared-worker async delivery. See the [30 December results](dispatch-cost.md) for the current version. We keep this page as the baseline.

**The largest difference was how long an async event waited for its receiver.** In a burst of 2,000 posts to four Win64 subscribers, the median p95 across five runs was 87.7 ms for EventNexus weak and 91.6 ms for strong. iPub and EventHorizon recorded 49.0 and 64.7 microseconds. The peak working sets of all four were within 0.2 MiB of each other.

EventNexus queues deferred batches per topic and uses a private TTask pool. The other adapters submit async work to the default pool. With one hot topic and no limit on outstanding work, our publisher can get far ahead of delivery. The next measurement should separate queue wait from task scheduling, and compare a warm pool with a bounded burst. These results alone cannot attribute the gap to one of those costs.

Posting was much closer. On Win64, a batch for one weak receiver took 1.055 ms. Four receivers took 1.755 ms. That's four times as many deliveries for 1.66 times the elapsed time. The higher delivery rate does **not** mean we posted more events per second.

## Reading the results

Every row summarizes five fresh processes for elapsed time, throughput and peak memory, plus five separate processes for delivery latency. All 320 attempts succeeded. There were no retries or excluded samples. The [individual measurements](framework-samples.csv) show the variation. Win64 weak async with four subscribers ranged from 61.928 to 172.849 ms per batch. Small differences between configurations are hard to interpret on this host.

- **Batch** starts after subscription and includes allocating the events, posting them and waiting for the expected number of callbacks. Each run posts 2,000 events to one topic. Async runs include pool startup and retain the bus until process exit. If callbacks are still pending after the last post, the harness checks for completion between calls to `Sleep(1)`. The stopwatch keeps running until the poll observes completion. This can add roughly a Windows timer tick (nominally about 15.6 ms) and lower the reported rate. We did not measure timer resolution or scheduling delay. The 8.362 ms difference between the two other frameworks on Win64 with four subscribers is therefore inconclusive. Posting and the individual delivery timestamps avoid this poll.
- **Deliveries/s** divides 2,000 times the subscriber count by elapsed seconds. The harness checks the completion count. It does not verify each event ID separately.
- **Peak MiB** measures the process peak working set through exit, including the RTL, stacks and harness. We read `PeakWorkingSetSize` using the open process handle. It does not measure live Delphi allocations.
- **Latency** starts immediately before `Post` and ends at entry to the shared handler, before the completion lock. Each instrumented run records 2,000 or 8,000 durations. Each column gives the median of five nearest-rank percentiles. Clock reads and sample storage add overhead. The stock CSV's percentiles describe whole batches.

## Measurements

### Win32 posting

| Framework | Subscribers | Batch ms | Deliveries/s | Peak MiB | Latency p50 µs | p95 µs | p99 µs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| EventNexus weak | 1 | 1.121 | 1,784,121 | 12.94 | 0.2 | 0.3 | 0.3 |
| EventNexus strong | 1 | 1.090 | 1,834,862 | 12.93 | 0.2 | 0.3 | 0.3 |
| iPub | 1 | 0.850 | 2,352,941 | 12.72 | 0.3 | 0.3 | 0.3 |
| EventHorizon | 1 | 1.548 | 1,291,989 | 12.72 | 0.4 | 0.5 | 1.0 |
| EventNexus weak | 4 | 1.822 | 4,390,779 | 12.95 | 0.5 | 0.7 | 0.7 |
| EventNexus strong | 4 | 1.732 | 4,618,937 | 12.95 | 0.4 | 0.6 | 0.7 |
| iPub | 4 | 1.232 | 6,493,506 | 12.73 | 0.4 | 0.5 | 0.5 |
| EventHorizon | 4 | 1.927 | 4,151,530 | 12.71 | 0.5 | 0.7 | 1.0 |

### Win32 async

| Framework | Subscribers | Batch ms | Deliveries/s | Peak MiB | Latency p50 µs | p95 µs | p99 µs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| EventNexus weak | 1 | 32.437 | 61,657 | 14.71 | 9,683.8 | 17,630.9 | 18,239.5 |
| EventNexus strong | 1 | 33.646 | 59,442 | 14.70 | 9,777.2 | 17,641.1 | 18,372.1 |
| iPub | 1 | 18.115 | 110,405 | 15.44 | 6.5 | 99.3 | 1,198.2 |
| EventHorizon | 1 | 25.473 | 78,514 | 15.45 | 7.9 | 101.8 | 790.3 |
| EventNexus weak | 4 | 101.093 | 79,135 | 16.50 | 41,104.8 | 77,371.2 | 80,586.5 |
| EventNexus strong | 4 | 94.734 | 84,446 | 16.51 | 40,193.5 | 75,724.7 | 78,837.9 |
| iPub | 4 | 34.426 | 232,382 | 15.47 | 10.7 | 61.9 | 129.5 |
| EventHorizon | 4 | 34.924 | 229,068 | 15.46 | 11.6 | 125.2 | 210.0 |

### Win64 posting

| Framework | Subscribers | Batch ms | Deliveries/s | Peak MiB | Latency p50 µs | p95 µs | p99 µs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| EventNexus weak | 1 | 1.055 | 1,895,734 | 14.20 | 0.3 | 0.3 | 0.3 |
| EventNexus strong | 1 | 1.028 | 1,945,525 | 14.20 | 0.2 | 0.3 | 0.3 |
| iPub | 1 | 0.791 | 2,528,445 | 13.93 | 0.2 | 0.3 | 0.3 |
| EventHorizon | 1 | 1.210 | 1,652,892 | 13.89 | 0.3 | 0.3 | 0.7 |
| EventNexus weak | 4 | 1.755 | 4,558,404 | 14.23 | 0.5 | 0.7 | 0.7 |
| EventNexus strong | 4 | 1.694 | 4,722,550 | 14.22 | 0.5 | 0.7 | 0.7 |
| iPub | 4 | 1.078 | 7,421,150 | 13.92 | 0.3 | 0.4 | 0.5 |
| EventHorizon | 4 | 1.570 | 5,095,541 | 13.89 | 0.4 | 0.5 | 1.0 |

### Win64 async

| Framework | Subscribers | Batch ms | Deliveries/s | Peak MiB | Latency p50 µs | p95 µs | p99 µs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| EventNexus weak | 1 | 39.387 | 50,778 | 16.59 | 10,864.2 | 20,258.7 | 21,085.7 |
| EventNexus strong | 1 | 30.406 | 65,776 | 16.59 | 9,974.2 | 19,076.7 | 19,855.7 |
| iPub | 1 | 19.894 | 100,532 | 17.36 | 7.8 | 517.3 | 2,188.2 |
| EventHorizon | 1 | 26.802 | 74,621 | 17.31 | 8.9 | 375.8 | 1,842.1 |
| EventNexus weak | 4 | 84.375 | 94,814 | 17.23 | 49,782.7 | 87,675.3 | 91,316.6 |
| EventNexus strong | 4 | 121.558 | 65,812 | 17.20 | 45,336.1 | 91,554.1 | 94,052.7 |
| iPub | 4 | 34.554 | 231,521 | 17.37 | 13.0 | 49.0 | 915.7 |
| EventHorizon | 4 | 26.192 | 305,436 | 17.38 | 13.5 | 64.7 | 958.5 |


## Replay

We used Delphi 12 (compiler 36.0), Release, on a Threadripper PRO 3975WX running Windows. The driver and its children shared an affinity mask of `0x3c3c00` (logical CPUs 10–13 and 18–21). These CPUs averaged 7.5% and 7% busy in the before and after snapshots. The machine was shared. Other work used 20–21% of the host in those snapshots. Treat this as a burst comparison on one machine.

Affinity limits where the workers run. The Delphi RTL sizes its pools using the processor count from `GetSystemInfo`. Under this mask we verified 32 logical processors reported to a 32-bit process and 64 to a 64-bit process. The private EventNexus pool requests minimums of 32 and 64 workers respectively. The default pool used by iPub and EventHorizon sets its minimums to 8 and 16. These are configuration values. Actual worker counts during delivery were not recorded.

Use a disposable checkout of `e09a150d241282d920e35d0be88a47972b27d610`. The Delphi inputs match `f177a7d`. Use Foundation `a9451d113e1b1ab3bc121044fe6685b040d6fed6` and the [pinned raw sources and SHA-256 checks](../../bench/readme.md#benchmark-prerequisites) for iPub `505c3603` and NX Horizon `53e6c630`. Keep the [latency patch](latency.patch) and [sampling script](sample_frameworks.py) from this report in a separate directory. Run from the checkout root in PowerShell 7 with 64-bit CPython 3.13.

```powershell
$report = 'C:\path\to\docs\benchmarks'
foreach ($variant in 'stock', 'latency') {
    if ($variant -eq 'latency') {
        git apply "$report/latency.patch"
        if ($LASTEXITCODE) { throw 'Patch failed' }
    }
    foreach ($platform in 'Win32', 'Win64') {
        $env:DCC_DcuOutput = [IO.Directory]::CreateDirectory("out/$variant-$platform").FullName
        .\build-delphi.bat bench\SchedulerCompare.dproj -config Release -platform $platform
        if ($LASTEXITCODE) { throw 'Build failed' }
        Copy-Item bench/SchedulerCompare.exe "bench/$variant-$platform.exe"
    }
}
python -B -c "import ctypes as c, runpy,sys; kernel=c.WinDLL('kernel32', use_last_error=True); kernel.SetProcessAffinityMask(c.c_void_p(-1),0x3c3c00) or sys.exit('affinity'); runpy.run_path(sys.argv[1],run_name='__main__')" "$report/sample_frameworks.py"
```

Choose eight available logical CPUs if this mask doesn't fit the host. Record the mask with any new results. The patch changes only the disposable benchmark source. It leaves the normal CSV format intact and prints the counter frequency, sample count and three percentile ticks separately.

The script shuffles the 32 combinations in each round with seed 1202. For each combination it runs the stock build, then the timing build. It checks the exit code, CSV fields, rate and percentile ordering. A failure stops the run. Move the previous CSV aside before another run. The script refuses to overwrite it. This example shows one stock invocation.

```bat
bench\stock-Win64.exe --skip-schedulers --framework=weak --events=2000 --consumers=4 --delivery=async --runs=1 --max-inflight=0 --csv=weak.csv
```
