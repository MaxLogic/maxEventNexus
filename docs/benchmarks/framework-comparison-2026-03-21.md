# Framework comparison, 21 March 2026

These results describe the March build of EventNexus. The later changes to dispatch, subscription lifetime and named routing are outside this measurement. See the [benchmark guide](../../bench/readme.md) for current commands and [separate routing measurements](../../bench/readme.md#named-routing-measurements).

We used `bench/run-framework-isolated.sh` to start a fresh `SchedulerCompare.exe` process for each sample on Win32 and Win64. Each process posted 2,000 events to two consumers with `--runs=1 --max-inflight=0` and either `--delivery=async` or `--delivery=posting`. We took the medians of five successful samples per row, allowing up to ten attempts. The Win32 weak subscription run needed nine attempts to yield five samples.

The times cover a whole run of 4,000 deliveries. The comparison uses only subscription and posting. It doesn't measure single-event latency or the cost of delayed posts, queue policies, tracing, sticky replay or coalescing. Both EventNexus variants use TTask. RawThread belongs to the separate scheduler comparison.

## Async on Win32

| Framework | Median run time (us) | Median deliveries/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 31003 | 129019 | 5 | 9 |
| EventNexus(TTask-strong) | 18856 | 212134 | 5 | 5 |
| iPub | 16493 | 242527 | 5 | 5 |
| EventHorizon | 16267 | 245896 | 5 | 5 |

## Async on Win64

| Framework | Median run time (us) | Median deliveries/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 35768 | 111831 | 5 | 5 |
| EventNexus(TTask-strong) | 23531 | 169988 | 5 | 6 |
| iPub | 9431 | 424133 | 5 | 5 |
| EventHorizon | 27335 | 146332 | 5 | 5 |

## Posting on Win32

| Framework | Median run time (us) | Median deliveries/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 856 | 4672897 | 5 | 5 |
| EventNexus(TTask-strong) | 783 | 5108556 | 5 | 5 |
| iPub | 644 | 6211180 | 5 | 5 |
| EventHorizon | 1687 | 2371072 | 5 | 5 |

## Posting on Win64

| Framework | Median run time (us) | Median deliveries/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 996 | 4016064 | 5 | 5 |
| EventNexus(TTask-strong) | 761 | 5256241 | 5 | 5 |
| iPub | 608 | 6578947 | 5 | 5 |
| EventHorizon | 1693 | 2362669 | 5 | 5 |
