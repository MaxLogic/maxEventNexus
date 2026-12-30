# EventNexus samples

Start with [ManualSubscribeSample.dpr](ManualSubscribeSample.dpr). It subscribes a worker method, posts an integer and prints `ping 42`. Build and run it from the repository root in a Windows command prompt with Delphi 12 installed.

```bat
git submodule update --init --recursive
.\build-delphi.bat samples\ManualSubscribeSample.dproj -config Release -platform Win32
samples\ManualSubscribeSample.exe
```

Use the linked `.dpr` programs. The four older `.pas` programs with matching names are historical copies and are outside the sample projects. To build a different sample, substitute the matching `.dproj` filename. The [group project](../maxEventNexusGroup.groupproj) includes the tests and comparison benchmarks, so it also needs the [benchmark dependencies](../bench/readme.md#benchmark-prerequisites). Build the optional cron sample separately.

## Subscriptions and scheduling

- [AutoSubscribeSample](AutoSubscribeSample.dpr) handles the same integer through `[maxSubscribe]`. It enables method RTTI so `AutoSubscribe` can find the handler.
- [ConsoleSample](ConsoleSample.dpr) posts typed values, named signals and GUID-bearing interfaces. Pass `raw`, `maxasync` or `ttask` to select a scheduler explicitly. With no argument, the sample uses the default maxAsync scheduler.
- [UISample](UISample.dpr) updates a VCL label from a worker using `Main` delivery. [UISampleConsole](UISampleConsole.dpr) coalesces a stream of integers without a form. The [console fallback policy](../README.md#delivery-modes-and-main-thread-policy) applies there.
- [CronSample](CronSample.dpr) posts an interval and a cron signal to an isolated bus. It triggers the daily job with `RunNow` so you can test it without waiting until 02:00. We tested with maxCron 2.3 at `9f71611`. The project looks for `maxCron.pas` in `..\..\maxCron\maxCron` relative to the project file. Set `MaxCronRoot` to override it. See [recurring posts](../README.md#recurring-posts-with-maxcron).

## Mailboxes

[MailboxWorkerSample](MailboxWorkerSample.dpr) creates a mailbox on the receiving thread and calls `PumpOne(100)` so the worker can notice termination even when the caller exits before posting. Use `PumpOne(cMaxWaitInfinite)` when a message or `Close` will always wake the receiver. Use `PumpAll` if an existing loop decides when to drain the queue.

[MailboxWorkerIntegrationSample](MailboxWorkerIntegrationSample.dpr) adds a return path. The worker receives `worker.job` commands, sends typed progress and results to the caller's mailbox, then exits on `worker.stop`.

| Scenario | Run |
| --- | --- |
| Typed, named and GUID events share one FIFO queue | [MailboxTopicFamiliesSample](MailboxTopicFamiliesSample.dpr) |
| Several jobs send progress faster than the receiver can display it | [MailboxLatestWinsSample](MailboxLatestWinsSample.dpr) |
| A full mailbox rejects the next arrival with `MailboxDropNewest` | [MailboxOverflowSample](MailboxOverflowSample.dpr) |
| A bus resets or the owner closes a mailbox with pending items | [MailboxClearShutdownSample](MailboxClearShutdownSample.dpr) |

In application code, keep an `ImaxSubscription` field for each handler. When other threads can still be using a receiver, follow the [shutdown sequence](../README.md#receiver-shutdown) before freeing it.
