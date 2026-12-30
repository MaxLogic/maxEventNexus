# Dispatch cost and async delivery, 30 December 2026

**In our tests, a synchronous EventNexus post costs less than a third of the time iPub Messaging or NX Horizon need, and async bursts finish 3 to 17 times sooner.** It does not deliver every single async event three times faster. That depends on how fast events arrive.

| Workload | Best peer time / our time | At least 3x? |
| --- | ---: | --- |
| Synchronous post, reused event | 4.7-6.9 | Yes, in all 8 configurations |
| Synchronous post, new event each time | 3.1-3.5 | Yes, in all 8 configurations |
| Async burst of 2,000 events, time until the last callback | 2.98-17.3 | In 11 of 12. Win64 strong with one subscriber reached 2.98 |
| Async, one event every 30 us, delivery latency | 0.9-3.4 median and p95, 0.9-7.2 p99 | Mostly no |
| Async, one event every 200 us, delivery latency | 0.8-2.7 | No |
| Async burst with four subscribers, latency of one event | below 0.4 | No, ours is slower |

A value above 1 means EventNexus is faster. "Best peer" is the faster of the other two in each configuration. Every figure compares medians of five fresh processes. The handlers do almost no work, so these numbers show framework overhead. A handler that takes longer than a microsecond will hide most of the difference in a synchronous post.

## What changed

- A synchronous post claims an idle topic with one atomic operation. It used to enter a monitor and copy the subscriber list.
- Consecutive async posts to a topic run on one worker in post order. The bus used to schedule each callback separately and wait for it before scheduling the next.

The [older comparison tool](framework-comparison-current.md) on the same machine and CPUs shows the effect. A Win64 synchronous batch of 2,000 posts to one weak subscriber fell from 1.055 to 0.262 ms. The async batch with four weak subscribers fell from 84.4 to 7.0 ms, and p95 delivery latency from 87.7 to 0.49 ms. An intermediate version with a [smaller worker pool](async-profile.md) had already cut that latency to 53.0 ms.

That tool puts the synchronous advantage at 3.0-3.2 with one subscriber and 2.3-2.6 with four. Its shared handler takes a lock for every callback, which adds the same cost to every framework. Its async batch time ends at a `Sleep(1)` poll that can add a timer tick, so we don't use it for the async claim. See the [new samples](framework-samples-2026-12-30.csv).

## Synchronous posting

Nanoseconds per post. Each cell shows the median and the range of five processes. "New event" also creates and frees one interfaced object per post, which costs every framework about the same.

| Target | Subscribers | Measure | EventNexus weak | EventNexus strong | iPub | NX Horizon | Best peer / ours |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | reused event | 43 (42-44) | 43 (42-43) | 294 (289-301) | 610 (594-626) | 6.81-6.86 |
| Win32 | 1 | new event | 117 (116-118) | 116 (115-117) | 400 (393-412) | 735 (718-739) | 3.41-3.43 |
| Win32 | 4 | reused event | 78 (77-78) | 85 (82-91) | 405 (404-410) | 721 (716-741) | 4.76-5.21 |
| Win32 | 4 | new event | 151 (149-151) | 148 (146-171) | 515 (511-521) | 852 (838-880) | 3.42-3.48 |
| Win64 | 1 | reused event | 38 (38-41) | 38 (38-39) | 263 (261-268) | 477 (467-483) | 6.82-6.82 |
| Win64 | 1 | new event | 112 (112-115) | 112 (110-116) | 364 (355-370) | 588 (576-596) | 3.24-3.26 |
| Win64 | 4 | reused event | 76 (75-78) | 75 (74-108) | 354 (347-360) | 585 (578-597) | 4.65-4.73 |
| Win64 | 4 | new event | 146 (145-153) | 144 (141-234) | 450 (444-462) | 697 (681-708) | 3.07-3.12 |

## Async bursts

The publisher posts 2,000 events without a pause. Times are in microseconds until the last callback has finished.

| Target | Subscribers | Measure | EventNexus weak | EventNexus strong | EventNexus maxAsync | iPub | NX Horizon | Best peer / ours |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | batch | 1,779 (749-1,811) | 700 (661-1,649) | 844 (700-1,861) | 6,187 (5,720-6,644) | 6,841 (6,215-7,189) | 3.48-8.84 |
| Win32 | 4 | batch | 1,351 (1,265-1,446) | 1,328 (972-1,458) | 1,218 (963-1,399) | 18,657 (15,845-20,690) | 20,036 (18,987-21,837) | 13.8-15.3 |
| Win64 | 1 | batch | 681 (646-1,698) | 1,806 (591-1,957) | 618 (581-1,326) | 5,389 (5,196-5,917) | 6,165 (5,652-6,430) | 2.98-8.72 |
| Win64 | 4 | batch | 1,368 (903-1,409) | 1,468 (842-1,489) | 1,022 (884-1,551) | 17,688 (15,479-20,253) | 18,018 (17,420-19,666) | 12.0-17.3 |

With one subscriber our batches fall into two groups, near 0.7 and 1.7 ms. In a separate check a batch used exactly one scheduled task in both groups. Our reading is that the time depends on whether Windows places the publisher and the worker on cores that share a cache. The slow group is why one configuration misses 3x.

Latency tells a different story when a burst goes to four subscribers. Our publisher finishes in about a millisecond while the single worker still has a queue. An average event therefore waits longer in that queue, although the last one arrives far sooner. The other frameworks spend about ten times longer posting, so their workers keep up.

| Target | Subscribers | Measure | EventNexus weak | EventNexus strong | EventNexus maxAsync | iPub | NX Horizon | Best peer / ours |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | p50 | 1.3 (0.5-1.5) | 0.5 (0.4-1.8) | 0.6 (0.5-1.6) | 7.3 (7.0-7.9) | 8.1 (6.7-8.7) | 5.62-14.6 |
| Win32 | 1 | p95 | 22.0 (9.2-29.9) | 9.9 (1.5-57.8) | 10.6 (1.8-44.9) | 85.9 (73.6-135.3) | 69.9 (60.4-77.8) | 3.18-7.06 |
| Win32 | 1 | p99 | 26.7 (12.5-34.4) | 17.6 (10.8-63.4) | 15.2 (10.7-48.3) | 122.2 (111.9-147.3) | 120.4 (104.1-131.0) | 4.51-7.92 |
| Win32 | 4 | p50 | 396.2 (383.1-426.3) | 292.1 (233.9-369.1) | 344.1 (248.8-464.1) | 10.2 (8.7-10.8) | 10.8 (10.6-11.1) | 0.03-0.03 |
| Win32 | 4 | p95 | 448.3 (420.7-587.8) | 437.5 (411.2-474.5) | 433.5 (420.5-501.6) | 79.8 (55.0-116.1) | 87.9 (64.2-111.0) | 0.18-0.18 |
| Win32 | 4 | p99 | 463.7 (424.3-594.4) | 446.9 (420.1-484.7) | 441.2 (435.7-504.1) | 141.9 (130.7-160.3) | 154.4 (143.6-163.3) | 0.31-0.32 |
| Win64 | 1 | p50 | 0.6 (0.5-26.5) | 2.9 (1.6-42.0) | 0.5 (0.5-12.8) | 9.8 (9.6-12.6) | 9.8 (8.7-13.5) | 3.38-19.6 |
| Win64 | 1 | p95 | 29.4 (7.8-65.3) | 32.2 (16.7-85.5) | 10.3 (6.5-225.1) | 101.4 (54.4-118.0) | 46.4 (37.9-82.0) | 1.44-4.50 |
| Win64 | 1 | p99 | 34.5 (11.1-75.8) | 35.8 (22.1-88.7) | 15.8 (12.2-241.3) | 128.2 (78.2-151.5) | 104.3 (68.4-115.0) | 2.91-6.60 |
| Win64 | 4 | p50 | 300.0 (246.3-421.9) | 357.8 (222.4-381.5) | 267.3 (239.8-374.3) | 12.9 (11.8-13.3) | 14.3 (13.3-15.1) | 0.04-0.05 |
| Win64 | 4 | p95 | 411.7 (346.0-507.3) | 466.2 (326.6-509.2) | 350.1 (295.6-529.2) | 43.8 (36.6-81.9) | 56.7 (46.3-71.7) | 0.09-0.13 |
| Win64 | 4 | p99 | 420.9 (351.7-517.9) | 469.5 (332.4-511.3) | 356.2 (298.0-545.5) | 117.3 (68.9-146.6) | 127.4 (109.1-130.9) | 0.25-0.33 |

## Async delivery at a fixed rate

These runs post at a fixed interval, so each framework receives the same load. Times are delivery latencies in microseconds, from the creation of the event to the entry of the handler.

One event every 30 us, 2,000 events:

| Target | Subscribers | Measure | EventNexus weak | EventNexus strong | EventNexus maxAsync | iPub | NX Horizon | Best peer / ours |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | p50 | 5.1 (4.0-8.2) | 6.7 (5.9-7.5) | 3.8 (1.8-8.2) | 13.1 (12.3-13.6) | 13.3 (11.5-13.4) | 1.96-3.45 |
| Win32 | 1 | p95 | 13.4 (12.0-17.9) | 14.6 (12.1-20.8) | 17.6 (16.2-18.5) | 16.2 (14.7-16.6) | 15.7 (13.7-16.5) | 0.89-1.17 |
| Win32 | 1 | p99 | 15.4 (13.9-20.9) | 16.3 (13.9-25.9) | 20.4 (18.4-21.6) | 19.5 (17.0-20.2) | 18.3 (16.8-20.3) | 0.90-1.19 |
| Win32 | 4 | p50 | 6.9 (4.3-8.4) | 7.7 (3.9-9.9) | 8.2 (5.2-12.1) | 13.7 (13.0-14.6) | 14.0 (13.4-14.4) | 1.67-1.99 |
| Win32 | 4 | p95 | 15.2 (12.3-15.8) | 14.4 (12.3-16.4) | 17.7 (16.8-17.8) | 26.8 (22.4-43.2) | 28.0 (23.6-28.7) | 1.51-1.86 |
| Win32 | 4 | p99 | 18.3 (13.4-19.7) | 17.6 (14.0-20.5) | 20.4 (18.7-20.7) | 114.0 (86.0-122.0) | 105.8 (98.2-114.2) | 5.19-6.01 |
| Win64 | 1 | p50 | 7.6 (4.1-10.0) | 8.0 (7.0-8.6) | 8.0 (8.0-9.6) | 13.2 (11.1-15.9) | 13.4 (11.2-15.2) | 1.65-1.74 |
| Win64 | 1 | p95 | 14.2 (12.0-17.3) | 12.8 (12.6-14.8) | 16.9 (14.2-22.3) | 17.8 (13.6-27.1) | 18.5 (13.9-26.7) | 1.05-1.39 |
| Win64 | 1 | p99 | 17.2 (14.3-20.9) | 16.5 (15.8-18.3) | 21.0 (18.0-26.6) | 21.4 (15.2-158.5) | 22.0 (20.1-156.3) | 1.02-1.30 |
| Win64 | 4 | p50 | 9.3 (8.1-10.2) | 8.5 (7.2-10.1) | 8.0 (7.9-8.1) | 13.8 (12.0-14.2) | 14.4 (13.1-15.2) | 1.48-1.73 |
| Win64 | 4 | p95 | 15.2 (13.0-20.2) | 14.4 (13.2-15.5) | 16.3 (16.2-21.6) | 36.7 (31.9-46.0) | 35.6 (28.2-54.9) | 2.18-2.47 |
| Win64 | 4 | p99 | 19.2 (15.7-25.9) | 17.8 (15.8-19.2) | 19.9 (18.9-25.5) | 127.5 (119.7-136.9) | 132.5 (116.7-149.5) | 6.41-7.16 |

One event every 200 us, 500 events:

| Target | Subscribers | Measure | EventNexus weak | EventNexus strong | EventNexus maxAsync | iPub | NX Horizon | Best peer / ours |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | p50 | 11.6 (11.3-13.6) | 11.3 (11.1-12.0) | 14.7 (14.2-17.5) | 12.5 (11.5-13.1) | 12.4 (11.9-14.6) | 0.84-1.10 |
| Win32 | 1 | p95 | 17.3 (15.4-19.9) | 13.9 (12.9-17.4) | 19.7 (18.5-22.7) | 16.6 (13.9-18.4) | 17.1 (14.9-20.5) | 0.84-1.19 |
| Win32 | 1 | p99 | 19.3 (18.5-26.3) | 18.3 (15.2-22.3) | 22.0 (20.7-26.1) | 18.5 (16.5-21.4) | 19.0 (17.3-28.6) | 0.84-1.01 |
| Win32 | 4 | p50 | 11.9 (11.5-12.4) | 12.2 (11.9-24.8) | 15.3 (14.9-17.4) | 24.3 (23.6-30.9) | 25.1 (23.7-27.1) | 1.59-2.04 |
| Win32 | 4 | p95 | 16.0 (13.0-18.5) | 18.6 (15.4-151.1) | 21.6 (18.8-22.4) | 36.2 (32.9-51.3) | 36.6 (35.4-40.2) | 1.68-2.26 |
| Win32 | 4 | p99 | 19.2 (15.8-23.2) | 21.9 (18.4-468.7) | 24.5 (21.7-25.9) | 52.5 (42.2-182.3) | 54.6 (50.9-59.8) | 2.14-2.73 |
| Win64 | 1 | p50 | 12.1 (11.4-13.5) | 11.8 (11.2-16.8) | 15.0 (14.0-15.3) | 12.8 (12.2-13.7) | 11.9 (11.4-13.7) | 0.79-1.01 |
| Win64 | 1 | p95 | 18.5 (13.2-19.9) | 17.3 (13.3-21.3) | 19.9 (17.6-20.9) | 16.9 (15.8-18.8) | 15.3 (13.9-18.2) | 0.77-0.88 |
| Win64 | 1 | p99 | 21.3 (15.1-26.5) | 20.7 (16.5-25.1) | 23.1 (19.1-24.2) | 19.7 (18.6-22.6) | 17.7 (16.3-20.0) | 0.77-0.86 |
| Win64 | 4 | p50 | 12.3 (12.2-12.9) | 12.6 (11.9-13.6) | 15.7 (13.6-17.1) | 22.3 (21.9-25.3) | 22.7 (21.9-25.0) | 1.42-1.81 |
| Win64 | 4 | p95 | 16.4 (15.6-19.3) | 18.1 (13.8-20.4) | 20.5 (17.1-23.2) | 29.2 (28.7-37.0) | 30.0 (28.7-35.2) | 1.42-1.78 |
| Win64 | 4 | p99 | 19.7 (18.3-23.0) | 20.1 (17.3-23.4) | 25.8 (19.3-33.0) | 37.2 (35.1-61.2) | 41.7 (36.6-47.6) | 1.44-1.89 |

At 200 us the worker has gone back to sleep before the next event arrives. Waking a thread then takes most of the time in all three frameworks. We could avoid it by keeping a worker spinning, but that would burn a CPU core while nothing happens. With four subscribers we wake one worker where the others start four tasks, which explains our lead there.

## When another design is faster

The frameworks promise different things for async handlers of one topic.

| Framework | Post order kept? | Two callbacks of one subscriber at once? | Two subscribers at once? |
| --- | --- | --- | --- |
| EventNexus | Yes | No | No |
| iPub | No | No, a lock per subscriber | Yes |
| NX Horizon | No | Yes | Yes |

For slow or CPU-heavy handlers the last two use more cores, NX Horizon most of all. With EventNexus, use separate topics or hand the work to your own pool. We did not measure that case.

## How we measured

We used Delphi 12 Release builds of commit `c4448b9` on a shared Threadripper PRO 3975WX running Windows. A later commit fixed the counters and the shared cache slot. We repeated the synchronous runs with it and saw no difference. All processes shared the affinity mask `0x3c3c00` (eight logical CPUs). The peers are the [pinned sources](../../bench/readme.md#benchmark-prerequisites). `weak` and `strong` use the TTask scheduler. `maxasync` is a weak subscription on the default scheduler.

[DispatchCost](../../bench/DispatchCost.dpr) sends the same interfaced event through each framework's normal API and checks the ID total of every receiver. Each process runs a warmup and then seven synchronous or five async batches, and reports their medians. The [sampling script](sample_dispatch.py) shuffles all 76 configurations in each of five rounds. All 380 processes succeeded. The [samples](dispatch-samples.csv) contain every process. See the [benchmark guide](../../bench/readme.md#dispatch-cost) to repeat the run.

We did not test an unpinned process, several publishers on one topic or other processors.
