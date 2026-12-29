# Benchmark CSV files

Build the [benchmark programs](../../bench/readme.md#build) and run them from the repository root. Read `status` before using a timing. A failed measurement can look like a very fast run if you sort by elapsed time alone.

## Scheduler and framework results

`SchedulerCompare.exe` writes a new file at `--csv=<path>`. This command requests three runs per target with two subscribers and 2,000 posts per run.

```bat
bench\SchedulerCompare.exe --events=2000 --consumers=2 --runs=3 --delivery=posting --metrics-readers=1 --metrics-reads=5000 --csv=bench\posting.csv
```

```text
scenario,scheduler,delivery,consumers,events,runs,p50_us,p95_us,p99_us,avg_us,best_us,worst_us,avg_throughput_evt_s,total_metric_reads,avg_metric_reads_s,clock,percentile_method,status,error
```

The `scenario` column determines what `scheduler` identifies.

| Scenario | Expected labels for the command above |
| --- | --- |
| `scheduler-compare` | `raw-thread`, `maxAsync`, `TTask` |
| `framework-compare` | `EventNexus(TTask-weak)`, `EventNexus(TTask-strong)`, `iPub`, `EventHorizon` |

`delivery` records the requested mode (`posting`, `main`, `async` or `background`). The NX Horizon adapter maps `posting` to `Sync`, `main` to `MainAsync` and both `async` and `background` to `Async`. For modes other than `posting` the program limits maxAsync and each framework to one run per process. Use the actual `runs` column. With one run, all three percentiles equal that run's duration.

### Reading the measurements

- `clock` is `TStopwatch.GetTimeStamp`. The benchmark converts elapsed ticks to microseconds with `(ElapsedTicks * 1000000) div TStopwatch.Frequency`.
- `p50_us`, `p95_us` and `p99_us` use `nearest-rank` over whole runs, including the wait for deliveries to finish. `avg_us`, `best_us` and `worst_us` use those same run durations.
- `avg_throughput_evt_s` averages the delivery rates from individual runs. The example expects 4,000 handler calls per run from 2,000 posts.
- `total_metric_reads` sums reads across runs. `avg_metric_reads_s` averages the per-run rates. Framework comparisons disable metric readers.
- A failed target has `status=failed`, an explanation in `error` and zeroes in the measurement fields. The workload settings remain in the row.

### Checking a run

`SchedulerCompare` exits with code 0 when all selected targets succeed. If a target fails, the program finishes the other targets, writes the CSV if requested and exits with code 1. Check the `error` column or the console's `FAILED` lines for the cause.

For the unfiltered command above, check for one successful row per target. In PowerShell, run the following immediately after the executable.

```powershell
if ($LASTEXITCODE -ne 0) { throw 'SchedulerCompare failed' }
$rows = @(Import-Csv -LiteralPath 'bench\posting.csv')
$expected = @{
    'scheduler-compare' = 'raw-thread', 'maxAsync', 'TTask'
    'framework-compare' = 'EventNexus(TTask-weak)', 'EventNexus(TTask-strong)', 'iPub', 'EventHorizon'
}
if ($rows.Count -ne 7) { throw 'Expected seven benchmark rows' }
foreach ($scenario in $expected.Keys) {
    foreach ($name in $expected[$scenario]) {
        $target = @($rows | Where-Object { $_.scenario -eq $scenario -and $_.scheduler -eq $name })
        if ($target.Count -ne 1 -or $target[0].status -ne 'ok') {
            throw "Check $name in the CSV. $($target.error)"
        }
    }
}
```

Use a fresh output path for each run. If a process stops before writing its report, an older file at the same path can still exist.

## Mailbox results

`BenchHarness.exe` appends one row per invocation and writes the header when it creates a file. The [mailbox runner](../../build/run-mailbox-benchmark.bat) removes its two previous reports before running these workloads.

```bat
bench\BenchHarness.exe --mode=mailbox-direct --producers=4 --events=50000 --csv=build\analysis\mailbox-direct.csv
bench\BenchHarness.exe --mode=mailbox-bus --producers=4 --events=50000 --csv=build\analysis\mailbox-bus.csv
```

```text
scenario,target,producers,events,elapsed_us,throughput_ops_s,accepted,dropped,pumped,status,error
```

Both commands use one mailbox and one receiver thread (`--consumers=1`). The CLI takes events per producer. The CSV records the total, so the example should yield `events=200000`.

| Field | Meaning |
| --- | --- |
| `scenario` | Always `mailbox-benchmark` |
| `target` | `mailbox-direct` for `TryPost` or `mailbox-bus` for a subscribed receiver |
| `accepted`, `dropped` | How many submissions succeeded or were rejected |
| `pumped` | How many items ran on the owner thread |
| `elapsed_us`, `throughput_ops_s` | Time from starting the producers through draining the mailbox, and items pumped per second |
| `status`, `error` | `ok` on success or `failed` with a diagnostic |

For these unbounded workloads, require exit code zero, `status=ok`, `dropped=0` and `accepted=pumped=events`. Check each run separately when a file contains several rows.

## When to specialize the mailbox

EventNexus ships the portable mailbox. Before introducing a platform-specific implementation, collect at least five isolated samples per profile against that baseline. Require at least 25% higher median throughput for `mailbox-direct` and 15% for `mailbox-bus`. Reject a change that slows any maintained mailbox profile by more than 5% or changes close, clear, overflow or coalescing behavior.
