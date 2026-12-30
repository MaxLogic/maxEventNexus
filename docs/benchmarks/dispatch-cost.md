# Dispatch cost and async delivery, 30 December 2026

**In our tests, a synchronous EventNexus post costs about a third of the time iPub Messaging or NX Horizon need, or less. Async bursts with small handlers finish 4 to 13 times sooner.** It does not deliver every single async event three times faster, and handlers that do real work gain less. That depends on how fast events arrive and what the handlers do.

| Workload | Best peer time / `Async` time | Best peer time / `Parallel` time |
| --- | ---: | ---: |
| Synchronous post, reused event | 4.6-6.7 | does not apply |
| Synchronous post, new event each time | 2.9-3.5 | does not apply |
| Burst of 2,000 events, empty handlers | 3.8-12.6 | 2.5-4.2 |
| Burst of 1,000 events, handlers that work for 20 us | 0.2-0.7 | 1.3-1.6 |
| Burst of 50 events, handlers that work for 1 ms | 0.1-0.5 | 1.0-1.1 |
| One event every 30 us, latency | 0.95-6.6 median and p95, 0.8-12.7 p99 | 0.8-2.1 median and p95, 0.75-4.9 p99 |
| One event every 200 us, latency | 0.7-1.4 | 0.9-1.3 |
| Burst to four subscribers, latency of one event | 0.1-1.2 | below 0.4 |

A value above 1 means EventNexus is faster. "Best peer" is the faster of the other two in each configuration. Every figure compares medians of five fresh processes. One synchronous configuration misses 3x: Win64, four weak subscribers and a new event each time reach 2.91.

`Async` keeps the order of one subscriber's events, so heavy handlers of that subscriber run one after another. NX Horizon runs them at the same time in any order. Compare it with `Parallel` for such handlers. iPub also runs one callback per subscriber at a time, and `Async` was faster than iPub in every burst.

## What changed

- A synchronous post claims an idle topic with one atomic operation. It used to enter a monitor and copy the subscriber list.
- Every `Async` subscriber has its own queue. A few shared workers empty the queues of a topic. The bus used to schedule each callback separately and wait for it before scheduling the next, even if it belonged to another subscriber.
- `TmaxDelivery.Parallel` runs several callbacks of one subscriber at once.
- A thread that waits for a busy topic no longer sleeps for a Windows timer tick of about 16 ms.

The [older comparison tool](framework-comparison-current.md) on the same machine and CPUs shows the effect of the first two steps. We ran it with commit `c4448b9`, where one worker still served all subscribers of a topic. A Win64 synchronous batch of 2,000 posts to one weak subscriber fell from 1.055 to 0.262 ms. The async batch with four weak subscribers fell from 84.4 to 7.0 ms, and p95 delivery latency from 87.7 to 0.49 ms. An intermediate version with a [smaller worker pool](async-profile.md) had already cut that latency to 53.0 ms.

That tool puts the synchronous advantage at 3.0-3.2 with one subscriber and 2.3-2.6 with four. Its shared handler takes a lock for every callback, which adds the same cost to every framework. Its async batch time ends at a `Sleep(1)` poll that can add a timer tick, so we don't use it for the async claim. See the [samples](framework-samples-2026-12-30.csv).

## Synchronous posting

Nanoseconds per post. Each cell shows the median and the range of five processes. "New event" also creates and frees one interfaced object per post, which costs every framework about the same. The handlers do almost no work. A handler that takes longer than a microsecond hides most of the difference.

| Target | Subscribers | Measure | EventNexus weak | EventNexus strong | iPub | NX Horizon | Best peer / ours |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | reused event | 42.7 (42.3-43.2) | 42.9 (42.1-43.4) | 284 (279-289) | 614 (604-619) | 6.62-6.65 |
| Win32 | 1 | new event | 115 (113-117) | 114 (114-117) | 396 (389-399) | 730 (716-737) | 3.44-3.48 |
| Win32 | 4 | reused event | 77.5 (73.4-79.3) | 83.2 (79.9-84.4) | 394 (386-397) | 727 (709-740) | 4.74-5.09 |
| Win32 | 4 | new event | 150 (149-152) | 148 (147-149) | 519 (496-520) | 844 (826-862) | 3.45-3.50 |
| Win64 | 1 | reused event | 38.8 (38.3-41.0) | 38.1 (38.0-38.4) | 250 (244-252) | 470 (469-480) | 6.44-6.56 |
| Win64 | 1 | new event | 115 (114-116) | 114 (113-115) | 350 (341-359) | 578 (567-585) | 3.05-3.07 |
| Win64 | 4 | reused event | 75.7 (74.4-76.1) | 74.8 (74.3-75.0) | 348 (340-349) | 581 (570-597) | 4.60-4.66 |
| Win64 | 4 | new event | 154 (151-155) | 147 (146-148) | 448 (440-454) | 690 (671-700) | 2.91-3.04 |

## Async bursts

The publisher posts all events without a pause. Times are in microseconds until the last callback has finished. `Async weak`, `Async strong` and `Async maxAsync` differ in the subscription type and the scheduler.

2,000 events, empty handlers:

| Target | Subscribers | Measure | Async weak | Async strong | Async maxAsync | Parallel | iPub | NX Horizon | Best peer / Async | Best peer / Parallel |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | batch | 552 (534-1,622) | 561 (530-1,620) | 551 (504-1,627) | 2,194 (2,121-2,239) | 5,653 (5,535-6,065) | 7,274 (6,233-8,200) | 10.08-10.27 | 2.58 |
| Win32 | 4 | batch | 1,722 (1,446-1,968) | 1,532 (1,477-1,960) | 1,768 (1,618-2,045) | 4,620 (4,484-5,008) | 19,358 (16,910-19,615) | 20,772 (17,980-23,425) | 10.95-12.63 | 4.19 |
| Win64 | 1 | batch | 498 (472-1,616) | 1,470 (458-1,552) | 483 (430-562) | 2,231 (2,158-2,386) | 5,581 (5,171-6,879) | 5,846 (5,474-6,046) | 3.80-11.55 | 2.50 |
| Win64 | 4 | batch | 1,862 (1,384-1,873) | 1,807 (1,531-1,909) | 1,809 (1,782-1,863) | 4,452 (4,347-5,214) | 16,244 (15,341-18,084) | 16,852 (15,803-18,312) | 8.72-8.99 | 3.65 |

With one subscriber some `Async` batches take about 0.5 ms and others about 1.5 ms. In a separate check with an earlier version a batch used exactly one scheduled task in both groups. Our reading is that the time depends on whether Windows places the publisher and the worker on cores that share a cache.

1,000 events, each handler works for 20 us:

| Target | Subscribers | Measure | Async weak | Async strong | Async maxAsync | Parallel | iPub | NX Horizon | Best peer / Async | Best peer / Parallel |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | batch | 20,346 (20,315-20,402) | 20,316 (20,212-20,466) | 20,571 (20,332-20,862) | 2,970 (2,905-3,002) | 25,458 (25,172-33,916) | 4,251 (4,084-4,390) | 0.21-0.21 | 1.43 |
| Win32 | 4 | batch | 20,856 (20,807-20,930) | 20,752 (20,589-20,817) | 20,875 (20,703-20,973) | 11,018 (10,947-11,102) | 222,390 (182,434-849,724) | 13,925 (13,443-14,360) | 0.67-0.67 | 1.26 |
| Win64 | 1 | batch | 20,323 (20,316-20,551) | 20,380 (20,241-20,472) | 20,454 (20,390-20,566) | 2,924 (2,891-2,964) | 25,439 (24,852-25,715) | 4,595 (4,458-4,728) | 0.22-0.23 | 1.57 |
| Win64 | 4 | batch | 20,703 (20,601-20,770) | 20,712 (20,648-20,768) | 20,710 (20,671-20,797) | 10,975 (10,952-11,060) | 91,888 (29,428-192,335) | 14,807 (14,468-15,908) | 0.71-0.72 | 1.35 |

50 events, each handler works for 1 ms:

| Target | Subscribers | Measure | Async weak | Async strong | Async maxAsync | Parallel | iPub | NX Horizon | Best peer / Async | Best peer / Parallel |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | batch | 50,596 (50,318-50,892) | 50,416 (50,088-50,527) | 50,599 (50,458-50,833) | 7,174 (7,142-7,188) | 51,678 (51,380-52,805) | 7,180 (7,090-7,933) | 0.14-0.14 | 1.00 |
| Win32 | 4 | batch | 50,764 (50,718-50,857) | 50,887 (50,656-50,966) | 50,884 (50,654-51,042) | 25,614 (25,468-25,716) | 51,217 (51,020-51,735) | 25,946 (25,854-26,048) | 0.51-0.51 | 1.01 |
| Win64 | 1 | batch | 50,395 (50,270-50,626) | 50,661 (50,210-50,873) | 50,993 (50,740-51,116) | 7,202 (7,167-7,213) | 52,705 (52,362-53,808) | 7,140 (6,818-7,169) | 0.14-0.14 | 0.99 |
| Win64 | 4 | batch | 50,604 (50,384-51,228) | 50,675 (50,514-51,102) | 50,788 (50,564-51,020) | 25,606 (25,278-25,773) | 51,391 (50,314-51,753) | 27,559 (26,387-28,236) | 0.54-0.54 | 1.08 |

With eight logical CPUs, 50 callbacks of 1 ms need at least 7 ms. `Parallel` and NX Horizon both reach that limit with one subscriber, so the difference between them there is noise. The iPub batches with 20 us handlers and four subscribers vary a lot between processes. We did not look into the cause.

An early event can wait in a queue even if the whole burst finishes sooner. Our publisher finishes long before the handlers do, so an average event waits longer than with the other two. They spend most of the burst inside `Post`, and their workers keep up. These are the latencies of the burst with empty handlers:

| Target | Subscribers | Measure | Async weak | Async strong | Async maxAsync | Parallel | iPub | NX Horizon | Best peer / Async | Best peer / Parallel |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | p50 | 1.9 (1.0-6.9) | 2.0 (1.1-6.7) | 2.2 (1.2-6.9) | 22.8 (21.6-25.3) | 7.9 (5.7-8.7) | 7.7 (7.1-9.1) | 3.50-4.05 | 0.34 |
| Win32 | 1 | p95 | 28.7 (12.2-49.5) | 40.0 (23.2-42.5) | 20.1 (15.2-33.4) | 54.4 (52.1-119) | 84.7 (38.0-103) | 67.9 (60.1-82.2) | 1.70-3.38 | 1.25 |
| Win32 | 1 | p99 | 29.7 (16.0-58.2) | 43.7 (25.5-48.8) | 28.3 (20.5-34.4) | 82.7 (75.3-127) | 139 (88.6-145) | 124 (103-162) | 2.85-4.40 | 1.51 |
| Win32 | 4 | p50 | 63.4 (22.7-254) | 77.4 (19.6-193) | 67.2 (25.3-108) | 111 (93.4-148) | 10.3 (9.9-10.6) | 11.0 (10.6-11.2) | 0.13-0.16 | 0.09 |
| Win32 | 4 | p95 | 338 (114-556) | 247 (142-598) | 266 (127-504) | 355 (278-579) | 75.7 (45.1-116) | 93.6 (88.4-122) | 0.22-0.31 | 0.21 |
| Win32 | 4 | p99 | 364 (181-594) | 331 (204-656) | 321 (157-547) | 410 (292-600) | 153 (101-182) | 155 (131-175) | 0.42-0.48 | 0.37 |
| Win64 | 1 | p50 | 6.9 (1.3-7.9) | 1.5 (1.3-14.6) | 12.7 (2.7-24.6) | 22.3 (1.9-24.2) | 10.6 (10.3-11.9) | 11.2 (10.0-14.0) | 0.83-7.07 | 0.48 |
| Win64 | 1 | p95 | 27.3 (11.7-31.7) | 32.1 (25.3-65.1) | 31.0 (15.6-40.4) | 66.3 (46.5-120) | 87.6 (69.0-138) | 73.1 (30.7-95.6) | 2.28-2.68 | 1.10 |
| Win64 | 1 | p99 | 29.7 (18.8-33.8) | 37.3 (30.6-68.6) | 32.0 (15.8-51.8) | 93.5 (68.2-145) | 137 (111-163) | 127 (70.6-143) | 3.41-4.28 | 1.36 |
| Win64 | 4 | p50 | 18.9 (15.3-110) | 14.7 (13.7-74.7) | 18.7 (16.5-21.1) | 221 (69.7-249) | 13.3 (12.6-14.8) | 15.3 (13.5-16.5) | 0.70-0.90 | 0.06 |
| Win64 | 4 | p95 | 128 (79.3-434) | 79.9 (60.6-235) | 94.0 (81.3-168) | 492 (192-725) | 53.6 (51.0-73.0) | 55.0 (47.6-94.8) | 0.42-0.67 | 0.11 |
| Win64 | 4 | p99 | 196 (117-460) | 114 (104-275) | 126 (122-183) | 514 (266-739) | 132 (75.2-170) | 132 (85.7-161) | 0.67-1.15 | 0.26 |

## Async delivery at a fixed rate

These runs post at a fixed interval, so each framework receives the same load. Times are delivery latencies in microseconds, from the creation of the event to the entry of the handler.

One event every 30 us, 2,000 events:

| Target | Subscribers | Measure | Async weak | Async strong | Async maxAsync | Parallel | iPub | NX Horizon | Best peer / Async | Best peer / Parallel |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | p50 | 7.4 (6.3-7.9) | 6.2 (4.6-8.2) | 2.0 (1.4-5.9) | 6.4 (6.3-8.7) | 13.2 (12.4-13.7) | 13.3 (13.1-13.8) | 1.78-6.60 | 2.06 |
| Win32 | 1 | p95 | 13.7 (12.4-17.0) | 12.9 (11.6-14.6) | 16.1 (15.3-18.2) | 14.3 (13.2-16.1) | 15.8 (14.5-16.9) | 15.7 (15.5-17.8) | 0.98-1.22 | 1.10 |
| Win32 | 1 | p99 | 16.5 (16.1-20.9) | 14.9 (12.5-19.1) | 18.4 (16.8-22.2) | 16.0 (14.9-19.7) | 19.2 (18.5-20.3) | 17.9 (16.9-20.8) | 0.97-1.20 | 1.12 |
| Win32 | 4 | p50 | 7.8 (7.7-7.9) | 8.0 (7.7-8.1) | 7.4 (7.1-7.5) | 7.9 (7.7-8.0) | 13.5 (13.3-13.9) | 14.2 (13.9-14.3) | 1.69-1.82 | 1.71 |
| Win32 | 4 | p95 | 22.0 (20.7-25.8) | 23.9 (22.6-27.0) | 9.0 (8.7-9.2) | 21.9 (20.4-24.1) | 29.9 (22.5-34.2) | 28.9 (25.1-31.8) | 1.21-3.21 | 1.32 |
| Win32 | 4 | p99 | 26.4 (22.7-31.8) | 28.4 (25.8-30.8) | 10.2 (9.8-10.9) | 25.6 (22.1-26.9) | 104 (96.3-127) | 112 (95.2-114) | 3.64-10.15 | 4.04 |
| Win64 | 1 | p50 | 6.7 (3.3-8.1) | 8.0 (5.9-10.2) | 8.2 (8.1-8.3) | 7.7 (5.9-9.4) | 11.5 (11.1-12.5) | 11.7 (11.5-14.4) | 1.40-1.72 | 1.49 |
| Win64 | 1 | p95 | 14.1 (12.8-14.5) | 12.7 (12.5-14.8) | 14.2 (13.4-14.7) | 16.7 (13.5-20.2) | 13.5 (12.9-28.7) | 16.2 (13.6-19.3) | 0.95-1.06 | 0.81 |
| Win64 | 1 | p99 | 17.2 (14.5-19.1) | 15.7 (15.4-18.6) | 17.8 (17.0-18.6) | 19.7 (15.5-23.3) | 14.8 (14.2-158) | 18.2 (14.9-150) | 0.83-0.94 | 0.75 |
| Win64 | 4 | p50 | 7.9 (7.7-8.1) | 7.7 (7.6-7.8) | 7.4 (7.4-7.5) | 7.9 (7.8-8.1) | 13.9 (12.7-14.0) | 13.8 (12.3-14.7) | 1.75-1.86 | 1.75 |
| Win64 | 4 | p95 | 24.2 (21.2-24.9) | 23.2 (22.1-23.7) | 8.8 (8.7-9.4) | 23.4 (21.9-24.6) | 29.0 (28.1-32.0) | 31.8 (25.4-57.4) | 1.20-3.30 | 1.24 |
| Win64 | 4 | p99 | 27.4 (23.6-28.6) | 25.6 (24.3-29.6) | 10.0 (9.4-11.2) | 26.0 (23.3-29.6) | 127 (118-135) | 136 (107-143) | 4.64-12.71 | 4.89 |

One event every 200 us, 500 events:

| Target | Subscribers | Measure | Async weak | Async strong | Async maxAsync | Parallel | iPub | NX Horizon | Best peer / Async | Best peer / Parallel |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Win32 | 1 | p50 | 11.7 (11.2-11.9) | 11.5 (11.1-12.5) | 14.1 (13.3-15.2) | 12.0 (11.6-16.0) | 11.4 (11.2-14.4) | 12.4 (11.5-14.9) | 0.81-0.99 | 0.95 |
| Win32 | 1 | p95 | 16.0 (12.7-17.6) | 13.8 (13.3-18.3) | 19.5 (16.2-21.2) | 14.6 (13.1-22.1) | 13.7 (13.6-18.6) | 15.2 (13.6-19.1) | 0.70-0.99 | 0.94 |
| Win32 | 1 | p99 | 18.7 (15.5-20.3) | 16.8 (15.5-22.0) | 21.3 (17.8-24.9) | 17.6 (15.1-25.0) | 15.8 (15.3-20.2) | 19.1 (14.8-22.3) | 0.74-0.94 | 0.90 |
| Win32 | 4 | p50 | 18.0 (17.6-20.3) | 18.9 (17.7-21.3) | 20.8 (19.6-21.1) | 19.7 (17.0-22.3) | 22.6 (21.7-25.9) | 23.3 (22.3-26.0) | 1.09-1.26 | 1.15 |
| Win32 | 4 | p95 | 22.3 (20.7-26.0) | 26.4 (23.7-28.2) | 26.3 (22.7-27.1) | 26.9 (19.1-29.4) | 29.5 (27.7-37.3) | 29.9 (28.5-37.9) | 1.12-1.32 | 1.10 |
| Win32 | 4 | p99 | 27.1 (24.0-30.1) | 30.1 (27.3-32.1) | 29.5 (24.1-30.4) | 30.8 (21.7-36.5) | 36.4 (31.3-55.0) | 36.2 (34.8-53.4) | 1.20-1.34 | 1.18 |
| Win64 | 1 | p50 | 11.4 (11.2-11.7) | 11.6 (11.4-15.4) | 13.8 (12.9-14.7) | 12.4 (11.9-12.8) | 12.5 (11.7-13.1) | 12.4 (11.9-12.6) | 0.90-1.09 | 1.00 |
| Win64 | 1 | p95 | 13.3 (12.9-15.1) | 13.7 (12.9-22.0) | 17.0 (15.8-20.0) | 15.8 (14.2-17.1) | 15.5 (13.8-17.9) | 16.4 (14.6-17.7) | 0.91-1.17 | 0.98 |
| Win64 | 1 | p99 | 17.8 (14.7-18.4) | 17.6 (15.3-25.2) | 19.3 (19.0-22.1) | 18.4 (17.1-19.3) | 18.9 (15.7-19.7) | 17.6 (17.2-20.6) | 0.91-1.00 | 0.96 |
| Win64 | 4 | p50 | 17.9 (17.7-18.2) | 19.1 (17.2-25.5) | 19.6 (19.2-24.9) | 20.3 (18.3-21.8) | 23.5 (22.9-24.0) | 22.0 (20.4-23.1) | 1.12-1.23 | 1.08 |
| Win64 | 4 | p95 | 21.4 (20.1-22.3) | 22.1 (19.6-33.2) | 24.3 (23.1-34.3) | 27.5 (21.0-29.2) | 30.3 (29.9-32.2) | 28.7 (26.8-29.7) | 1.18-1.34 | 1.04 |
| Win64 | 4 | p99 | 26.8 (22.9-27.2) | 26.7 (22.2-37.4) | 28.4 (26.4-38.3) | 30.5 (26.3-34.8) | 38.8 (36.5-41.3) | 38.2 (36.3-40.2) | 1.35-1.43 | 1.25 |

At 200 us the worker has gone back to sleep before the next event arrives. Waking a thread then takes most of the time in all three frameworks. We could avoid it by keeping a worker spinning, but that would burn a CPU core while nothing happens.

## Which mode to choose

The frameworks promise different things for async handlers of one topic.

| Framework and mode | Post order kept for a subscriber? | Two callbacks of one subscriber at once? | Two subscribers at once? |
| --- | --- | --- | --- |
| EventNexus `Async` | Yes | No | Yes |
| EventNexus `Parallel` | No | Yes | Yes |
| iPub | No | No, a lock per subscriber | Yes |
| NX Horizon | No | Yes | Yes |

Use `Async` if the order matters, if the handler is short or if it changes state without a lock. Use `Parallel` for slow or CPU-heavy handlers that can run at the same time.

## How we measured

We used Delphi 12 Release builds of commit `2303bba` on a shared Threadripper PRO 3975WX running Windows. All processes shared the affinity mask `0x3c3c00` (eight logical CPUs). The peers are the [pinned sources](../../bench/readme.md#benchmark-prerequisites). `weak`, `strong` and `parallel` use the TTask scheduler. `maxAsync` is a weak subscription on the default scheduler.

[DispatchCost](../../bench/DispatchCost.dpr) sends the same interfaced event through each framework's normal API and checks the ID total of every receiver. Each process runs a warmup and then seven synchronous or five async batches, and reports their medians. The [sampling script](sample_dispatch.py) shuffles all 136 configurations in each of five rounds. All 680 processes succeeded. The [samples](dispatch-samples.csv) contain every process. See the [benchmark guide](../../bench/readme.md#dispatch-cost) to repeat the run.

We did not test an unpinned process, several publishers on one topic or other processors.
