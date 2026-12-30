# EventNexus

EventNexus is an in-process event bus for Delphi 12 and later. A publisher posts a value or a named signal. Each subscriber chooses where its handler runs. A form can receive updates on the UI thread while a worker handles commands on its own thread.

## Getting started

From the repository root, check out the version of MaxLogicFoundation used by this build.

```sh
git submodule update --init --recursive
```

Add the repository root and `lib\MaxLogicFoundation` to your project's Delphi unit search path. Here's a complete console application.

```pascal
program OrderEvents;

{$APPTYPE CONSOLE}

uses
  maxLogic.EventNexus.Core;

type
  TOrderPlaced = record
    Id: Integer;
  end;

procedure Run;
var
  lBus: TmaxBus;
  lOrder: TOrderPlaced;
  lSub: ImaxSubscription;
begin
  lBus := maxBusObj;
  lSub := lBus.Subscribe<TOrderPlaced>(
    procedure(const aOrder: TOrderPlaced)
    begin
      Writeln('Order ', aOrder.Id);
    end);
  try
    lOrder.Id := 42;
    lBus.Post<TOrderPlaced>(lOrder);
  finally
    lSub.Unsubscribe;
  end;
end;

begin
  Run;
end.
```

This prints `Order 42` before `Post` returns. The default delivery mode is `Posting`, and nothing else is posting to this topic. In a form or service, store the subscription in a field. Releasing the last reference unsubscribes the handler.

See the [sample programs](samples/readme.md) for complete projects. If you're upgrading, read the [migration guide](MIGRATION.md) before rebuilding. The `ImaxSubscription` interface ID and the rules for matching topic names have changed.

## Choosing a topic

| Route | Subscribe | Publish |
| --- | --- | --- |
| Delphi type | `Subscribe<T>` | `Post<T>` |
| Named signal without a payload | `SubscribeNamed` | `PostNamed` |
| Name and payload type | `SubscribeNamedOf<T>` | `PostNamedOf<T>` |
| Interface with a GUID | `SubscribeGuidOf<T>` | `PostGuidOf<T>` |

Use the same route and type at both ends. For example, `PostNamed('orders.ready')` signals that orders are ready. A subscriber expecting `SubscribeNamedOf<Integer>('orders.ready', ...)` only receives posts that also supply an integer.

### Named topics and wildcards

`SubscribeNamedWildcard('orders.*', ...)` matches named signals such as `orders.ready`. Use `*` to match every signal. Only one trailing asterisk is allowed. The bus visits exact matches first, then longer prefixes before shorter ones. Ties follow registration order. Scheduled handlers may finish in a different order.

Names use Foundation's `TFastCaseAwareComparer.OrdinalIgnoreCase`. Posting `ŁODZ` reaches both `łodz` and `ł*`. Either spelling reads the same counters and uses the same sticky settings and queue policy. Matching folds individual UTF-16 code units without locale rules, Unicode normalization or multi-character expansions. Mailbox keys remain case-sensitive.

### Registering methods with attributes

For a group of methods on one object, enable method RTTI and call `AutoSubscribe(lReceiver)`. An instance procedure marked `[maxSubscribe]` takes one value, `const` or `const [ref]` parameter. Use the default Delphi calling convention. A dynamic array such as `TArray<Integer>` is a single payload. An open array such as `array of Integer` needs a separate bound and raises `EmaxInvalidSubscription` at registration. The parameter type selects the route. An interface with a GUID uses the GUID route. With `[maxSubscribe('orders.ready')]`, a parameterless procedure handles the signal and a procedure with one parameter handles a named payload.

Calling `AutoSubscribe` again replaces the object's previous automatic registrations. An invalid signature leaves no methods registered. A sticky signal handler can call `AutoUnsubscribe(Self)` to stop the entire group during registration. Call `AutoUnsubscribe(lReceiver)` before destroying it. See [AutoSubscribeSample](samples/AutoSubscribeSample.dpr) for the RTTI directive and [receiver shutdown](#receiver-shutdown) for waitable registration.

### Shared and isolated buses

`maxBus` returns the shared `ImaxBus`. Call `maxBus.PostNamed('refresh')` to send a signal. The same bus exposes `ImaxBusAdvanced` for sticky signals, `ImaxBusQueues` for named queue policies and `ImaxBusMetrics` for statistics.

Delphi doesn't allow [generic methods on interfaces](docs/decisions/ADR-0002-delphi-interface-bridge.md). Use `maxBusObj` to call `Subscribe<T>` and `Post<T>` on the shared bus.

For an isolated bus, keep the owning interface alive while using the object returned by `maxBusObj(lOwner)`. Add `maxLogic.EventNexus.Threading.MaxAsync` to the `uses` clause for this example.

```pascal
var
  lOwner: ImaxBus;
  lBus: TmaxBus;
begin
  lOwner := TmaxBus.Create(CreateMaxAsyncScheduler);
  lBus := maxBusObj(lOwner);
  lBus.EnableSticky<Integer>(True);
  lBus.Post<Integer>(42);
end;
```

Don't free the borrowed object. Avoid capturing the owning interface in the bus's own handlers, which can create a reference cycle.

## Delivery modes and main-thread policy

| `TmaxDelivery` | Where the handler runs |
| --- | --- |
| `Posting` | Inline on the thread dispatching the event. If the topic is busy, the thread draining its queue may handle the post. |
| `Main` | Inline on the main thread. In a GUI application, the scheduler queues calls from other threads to the main thread. |
| `Async` | Through the bus's scheduler. One subscriber gets its events in post order, one at a time. |
| `Parallel` | Through the bus's scheduler. One subscriber can handle several events at once, in any order. |
| `Background` | Through the scheduler when called from the main thread, inline on other threads. |

The bus treats its creating thread as the main thread and also checks the scheduler's `IsMainThread`. If you rely on `Main` or `Background`, create the bus on the UI thread. For the shared bus, that means calling `maxBus` before you start any workers.

In a console application, `Main` delivery from a worker defaults to `DegradeToPosting`. That means the worker can run the handler itself. Set `maxSetMainThreadPolicy(TmaxMainThreadPolicy.DegradeToAsync)` to use the scheduler instead, or choose `Strict` to raise `EmaxMainThreadRequired` when the call cannot be marshalled.

### Scheduling adapters

The shared bus uses [maxAsync](maxLogic.EventNexus.Threading.MaxAsync.pas) by default. Choose [TTask](maxLogic.EventNexus.Threading.TTask.pas) for the Delphi thread pool or [RawThread](maxLogic.EventNexus.Threading.RawThread.pas) for dedicated threads.

Pass an `IEventNexusScheduler` to `maxSetAsyncScheduler` to change the shared scheduler. For example, with the TTask adapter in your `uses` clause, call `maxSetAsyncScheduler(CreateTTaskScheduler)`. Pass `nil` to restore the default. Work already in progress may finish on the previous scheduler.

### Order and parallel handlers

With `Async`, each payload subscriber has its own queue. It gets events in post order and never runs twice at once, so its handler can use its own fields without a lock. Different subscribers of a topic run in parallel and don't wait for each other. Protect any state they share.

Choose `Parallel` for slow or CPU-heavy handlers that don't need the order. The bus then calls the same handler from several threads at once, so the handler must be thread-safe.

Both modes also work with `AutoSubscribe`. One topic uses at most one worker per logical CPU, or eight on smaller machines. If handlers block for a long time and fill all of them, later events of that topic wait.

A named signal without a payload has no such queue. Each `Async` or `Parallel` callback is scheduled on its own and can overlap another one.

The maxAsync queue is bounded. A thread that posts to a full queue waits for space. A handler on one of its workers waits only briefly, because the workers must keep running. If maxAsync rejects a submission, the adapter tries a dedicated thread and can fall back to inline execution if that fails too. For code that must run on one specific worker, use a mailbox.

## Mailbox delivery

Create a `TmaxMailbox` on the thread that will handle its messages. That thread calls `PumpOne` or `PumpAll`. Pumping from another thread raises `EmaxMailboxWrongThread`. Include `maxLogic.EventNexus.Mailbox` alongside `maxLogic.EventNexus.Core`.

```pascal
var
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
begin
  lMailbox := TmaxMailbox.Create;
  lSub := maxBusObj.SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      Writeln(aValue);
    end);
  try
    maxBusObj.Post<Integer>(42);
    lMailbox.PumpAll;  // Prints 42 here, even though we posted on the owner thread.
  finally
    lSub.Unsubscribe;
  end;
end;
```

The other routes use `SubscribeNamedIn`, `SubscribeNamedOfIn<T>` and `SubscribeGuidOfIn<T>`. The [worker example](samples/MailboxWorkerIntegrationSample.dpr) uses two mailboxes so commands go to the worker and progress comes back to the caller.

`PumpOne` skips cancelled entries and waits for one live callback within the original timeout. A zero timeout checks the queue without waiting.

A mailbox starts with an unbounded FIFO queue. All subscriptions and direct `TryPost` calls share its capacity. Set `TmaxMailboxPolicy` at construction to use `MailboxDropNewest`, `MailboxDropOldest`, `MailboxBlock` or `MailboxDeadline`. A topic's queue policy has no effect on mailbox capacity. Temporary mailbox overflow drops only that delivery and leaves the subscription active. A blocking post to a full mailbox can deadlock if the posting thread is the only one that can pump it.

`Close(False)` rejects new work and lets the owner drain the queue. `Close(True)` discards pending items. An item the owner already took from the queue may still finish.

## Receiver shutdown

`Unsubscribe` stops new invocations. A handler that has already started can still touch its receiver. If a form subscribes to two topics, shut down both subscriptions before waiting on either one.

```pascal
lOrders.Unsubscribe;
lPrices.Unsubscribe;
if lOrders.WaitAndUnsubscribe(5000) and lPrices.WaitAndUnsubscribe(5000) then
  lReceiver.Free;
```

Each wait has its own timeout in milliseconds. If either call returns `False`, keep the receiver, bus and handles alive and retry later. The subscriptions stay inactive. A timeout of zero polls. A handler trying to wait for itself, even through a nested post, gets `False` immediately.

Waiting never pumps a mailbox or the main thread. Avoid blocking a thread that an active handler needs. Pending callbacks and sticky replays skip inactive subscriptions. `AutoUnsubscribe` cannot wait for an attributed method already in progress. If teardown can overlap a callback, use `lGroup := AutoSubscribeWaitable(lReceiver)` in place of `AutoSubscribe`. Keep that handle and call `lGroup.WaitAndUnsubscribe(5000)` before freeing the receiver. The group stops every method before waiting and shares one timeout across them. A timed-out handle remains usable after `Clear` or a rebind. It covers only its own registration. Serialize registration and teardown for the same object and drain the old group before replacing it.

### Object-method lifetime modes

The object-method overloads of `Subscribe<T>`, `SubscribeNamedOf<T>` and `SubscribeGuidOf<T>` track the target and skip destroyed objects. `SubscribeStrong<T>`, `SubscribeNamedOfStrong<T>` and `SubscribeGuidOfStrong<T>` skip those checks. You still own the receiver and must keep it alive until the last invocation finishes. If an anonymous method captures an object pointer, keep that object alive too.

On Delphi 12 Linux64, weak tracking reads `/proc/self/maps`. When necessary it uses `mprotect` to update a private, non-executable virtual method table page and restores its protection. Registration raises if safe tracking is unavailable. The [platform probe](tests/PlatformLifetimeProbe.dpr) exercises this on a live and a destroyed receiver.

### Isolated bus lifetime

Pending scheduler and mailbox entries don't keep an isolated bus alive. When destruction starts, handles become inactive, delayed posts stop being pending and queued callbacks are skipped. A queue can retain the payload until it processes or discards the entry. Call `Clear` first to purge the bus's pending mailbox items immediately.

An admitted asynchronous or mailbox callback holds an interface-owned bus until the callback finishes. For a manually owned `TmaxBus`, stop callers first and call `Free` outside its callbacks. Destruction can wait for admitted work, so keep callbacks independent of the thread releasing the bus.

## Posting results and errors

Use `Post` when you don't need to know whether the bus accepted an event. `TryPost` returns `False` on rejection, but a post with no topic is a successful no-op. Use `PostResult<T>`, `PostResultNamed`, `PostResultNamedOf<T>` or `PostResultGuidOf<T>` when that difference matters.

| Result | What the caller knows |
| --- | --- |
| `NoTopic` | No matching topic exists and no sticky setting or wildcard requires one. |
| `Dropped` | The topic rejected the post, or every receiver that could accept it rejected it during the call. |
| `Coalesced` | The topic accepted the value for a later flush. Another value with the same key can replace it. |
| `Queued` | The topic was busy, the bus deferred dispatch, or a mailbox accepted the item. |
| `DispatchedInline` | The bus processed the post inline. It may have cached a value or scheduled a handler to run later. |

A post result describes what the bus knew when it returned. Skipping a dead or unsubscribed receiver counts as a successful no-op. One mailbox can reject an event while another accepts it. Check `DroppedTotal` for later drops.

All three posting styles can raise `EmaxDispatchError` for synchronous handler failures. The thread draining a topic finishes the accepted work before reporting the errors. Inspect `Details` for the topic, delivery mode, subscriber kind, token, index and exception. `PostMany<T>`, `PostManyNamedOf<T>` and `PostManyGuidOf<T>` post in input order and combine dispatch errors at the end of the batch. If a strict `Main` refusal follows another handler failure, the aggregate includes both. A bare `EmaxMainThreadRequired` stops a batch at that item. If earlier items failed, the bus combines those errors with the refusal.

Register a callback with `maxSetAsyncErrorHandler` to observe failures from scheduled callbacks, coalesced flushes and delayed posts. If a sticky replay drains a waiting post, the hook receives that post's errors and registration returns the subscription handle. Each failed `Main` or `Background` callback reaches the hook once. When the callback runs inline, its error also reaches the poster even if the next subscriber runs later. Without a hook, the publisher can miss those failures.

## Queue policies

When a topic is busy, later posts wait in its queue. `MaxDepth` counts waiting items. Zero means unbounded. Choose a [preset](docs/decisions/ADR-0001-queue-policy-presets.md) based on what you can afford to lose when that queue fills.

| Preset | MaxDepth | When full |
| --- | ---: | --- |
| `State` | 256 | `DropOldest` makes room for the latest state. |
| `Action` | 1024 | `Deadline` allows 2,000 microseconds. A queued item can expire before dispatch. |
| `ControlPlane` | 1 | `Block` waits for space. |
| `Unspecified` | 0 | The queue is unbounded. Its configured `DropNewest` policy has no limit to enforce. |

```pascal
maxSetQueuePresetNamed('orders.state', TmaxQueuePreset.State);
maxSetQueuePresetForType(TypeInfo(TOrderPlaced), TmaxQueuePreset.Action);
```

These helpers and `maxSetQueuePresetGuid` configure the shared bus. For an isolated bus, call the corresponding `SetQueuePreset*` methods on its `TmaxBus`.

For a custom limit, set `MaxDepth`, `Overflow` and `DeadlineUs` on a `TmaxQueuePolicy` and call `SetPolicyFor<T>`, `SetPolicyNamed` or `SetPolicyGuidOf<T>`. An explicit policy wins. A named payload otherwise uses the name preset, then the payload type preset, then `Unspecified`. Changing a preset updates topics that still inherit it. A name preset keeps priority even when another thread updates the type preset at the same time. Producers waiting for queue space recheck the new policy immediately.

With `Block`, a handler that fills its own topic queue cannot wait for itself to make room. The bus drops that extra post. Use `TryPost` or `PostResult` to detect the rejection. Other threads still wait for space.

## Sticky replay and coalescing

Use sticky replay when a new subscriber needs the last value accepted by the topic. A post rejected by the topic queue leaves the previous value in place. `EnableSticky<T>(True)` and `EnableStickyNamed(name, True)` cache it for late subscribers. Replay follows the subscriber's delivery mode, so a handler can run during registration. The replay comes before later events and does not need space in a bounded queue. If the scheduler rejects a replay, the subscription stays active. The bus counts the exception and calls the async error hook if installed. `AutoSubscribe` methods get the retained signal or payload too. Payloads arrive after all methods of the object are registered. Each new registration of an object replays it again.

Use coalescing when intermediate values can be discarded. For example, a progress display can keep one update per job. Choose where to discard older updates.

- **For every subscriber**, set a key function and a window in microseconds with `EnableCoalesceOf<T>`, `EnableCoalesceNamedOf<T>` or `EnableCoalesceGuidOf<T>`. The topic keeps the latest value per key until the flush, then delivers the values in the order they were posted, even across overlapping windows. If a key function posts again or finishes out of order, the later post still wins. A zero window still defers the flush. Changing the key function or window discards pending values. An event still waiting for queue space uses the window in effect when the topic accepts it. If the event enters that window, `PostResult` returns `Coalesced`.
- **For one mailbox subscription**, pass a key function when subscribing to a payload. A newer value replaces the pending item in its original queue position. Other subscriptions and keys keep their places. An empty key gives that subscription a single slot. The [progress sample](samples/MailboxLatestWinsSample.dpr) shows the order.

`Clear` removes subscriptions, pending bus work, sticky values, delayed posts and counters. It purges this bus's items from shared mailboxes and wakes producers waiting to deliver them. A cleared post cannot evict other work when its key function returns. Running handlers can still finish. It preserves sticky settings, queue policies, presets, coalescing rules, scheduler and main-thread identity.

## Delayed posting

`maxBus.PostDelayedNamed('orders.retry', 30000)` schedules a signal in 30 seconds. The `PostDelayed*` methods take **milliseconds**. Keep the returned `ImaxDelayedPost` to call `IsPending` or `Cancel`. Cancellation succeeds only while the post is pending. When the delay expires, the bus routes the event to the subscribers registered at that time.

The three built-in adapters share one timer thread for positive delays. It wakes for the earliest deadline and submits due work to the chosen adapter. RawThread still creates one thread per callback when it becomes due. A burst of simultaneous deadlines can therefore start many threads. Cancellation prevents delivery but the queue can retain the callback and its payload until the deadline.

A delay of zero permits immediate execution. A positive delay may round up to the timer's resolution. Scheduler requests and coalescing windows use **microseconds**, so a window of `100000` means 100 ms.

## Recurring posts with maxCron

For a recurring job, add `maxCron` and `maxLogic.EventNexus.Cron` to the `uses` clause. Set `MaxCronRoot` to the directory containing `maxCron.pas` when building the [cron sample](samples/CronSample.dpr). The rest of the library builds without maxCron.

```bat
.\build-delphi.bat samples\CronSample.dproj -config Release -platform Win32
samples\CronSample.exe
```

Given a `TmaxCron` instance and an `ImaxBus`, these schedules post a signal every 500 ms and another at 02:00.

```pascal
lCron.DefaultInvokeMode := imThread;
lCron.AddInterval('poll', 500, CronPost(lBus, 'jobs.poll')).Run;
lCron.Add('nightly', '0 2 * * *', CronPost(lBus, 'jobs.nightly')).Run;
```

`CronPost` retains the bus and posts on the maxCron callback thread. Subscribers choose their normal delivery mode. Stop an individual schedule with `Stop`. To shut down the scheduler, call `Shutdown(5000, spWait)` outside its callbacks and check for success before freeing it. Then drain or discard pending bus work and [stop the receivers](#receiver-shutdown).

## Metrics and tracing

`GetStatsNamed` combines the signal and payload types for one name. Use `GetStatsFor<T>` or `GetStatsGuidOf<T>` for the other routes and `GetTotals` for the whole bus. The topic list stays stable during a snapshot, but counters can change while you read them.

`maxSetMetricCallback` installs a sampler. `maxSetMetricSampleInterval(250)` limits how often a topic normally reports, in milliseconds. Use `maxSetDispatchTrace` to follow an individual invocation.

- `TraceEnqueue` records a topic queue operation with delivery `Posting`. Use the invocation events to see which subscribers ran.
- `TraceInvokeStart`, `TraceInvokeEnd` and `TraceInvokeError` describe handler calls. Mailbox callbacks report `Posting` on the pumping thread. Cancelled items produce no invocation trace. The subscriber index is `-1` when no snapshot position is available.

Trace and metric callbacks run outside topic monitors. If either raises, delivery continues, `maxObserverFailureCount` increases and the async error hook receives the exception. A failure in the hook increases the same counter. Each callback suppresses recursive calls to itself on the same thread.

Use the `maxSet*` functions to replace diagnostic callbacks concurrently. A call in progress can finish on the old instance. Direct writes to the legacy callback variables require external synchronization. A custom scheduler may receive its final release on its own worker. Hand off blocking shutdown to another thread in that case.

## Building and testing

- [Build and run the samples](samples/readme.md) for console, VCL, mailbox and maxCron projects.
- [Run DUnitX](tests/readme.md) on Windows or [run the native Linux64 suite in WSL](tests/readme.md#native-linux64-in-wsl). The integrated Windows checks also require the [comparison sources](bench/readme.md#benchmark-prerequisites).
- [Run the benchmarks](bench/readme.md), compare [dispatch cost and async delivery with other frameworks](docs/benchmarks/dispatch-cost.md) or inspect the [named routing measurements](bench/readme.md#named-routing-measurements).
- See the [change log](CHANGELOG.md) for release history and the [license](LICENSE) for terms of use.

### MaxLogicFoundation updates

Before merging or syncing EventNexus, compare the pinned commit with MaxLogicFoundation's `main` branch. To test an update from a clean checkout, run these commands from the repository root.

```sh
git submodule update --init --remote --checkout -- lib/MaxLogicFoundation
git -C lib/MaxLogicFoundation submodule update --init --recursive
git diff --submodule=log -- lib/MaxLogicFoundation
```

Review the diff, including the [StrUtils baseline](tests/readme.md#fixinsight-complexity-checks), and run the integrated checks before committing the new pin. If verification fails, keep the last verified commit.
