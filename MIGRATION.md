# EventNexus Migration Guide

This guide maps common iPub/NX Horizon usage into current EventNexus APIs and runtime behavior.

## Runtime shape to keep in mind

- Interface layer (`ImaxBus*`) is non-generic on Delphi.
- Generic APIs live on `TmaxBus`.
- Use `maxBusObj` (or `maxBusObj(aBusInterface)`) when we need generic `TmaxBus` calls.
- Object-method subscriptions are weak-liveness tracked by default; `SubscribeStrong*` variants intentionally opt out when we fully own subscriber lifetime.
- Test harness is DUnitX (`tests/MaxEventNexusTests.dpr`).

## Recommended subscription lifetime pattern

Rebuild consumers against the new `ImaxSubscription` IID. Custom implementations must add `WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean`.

Keep each explicit subscription handle until shutdown. Releasing the last reference or calling `Unsubscribe` prevents new calls. A handler that already entered can still use the receiver.

1. Stop sources such as maxCron and call `Unsubscribe` on all of the receiver's handles.
2. Call `WaitAndUnsubscribe(5000)` on each handle while keeping the receiver and bus alive. A zero timeout polls. A timeout or a wait from inside the same handler returns `False`. Retry from outside the handler.
3. Free the receiver only after every wait succeeds. Waiting never pumps main-thread or mailbox work. Avoid waiting on a thread needed by a running handler.

`AutoUnsubscribe` cannot wait. Use [explicit subscriptions](README.md#receiver-shutdown) when callbacks can overlap teardown.

## iPub to EventNexus mapping

These mappings use the [pinned comparison sources](bench/readme.md#benchmark-prerequisites). Use the same payload type on both sides of each EventNexus route.

| iPub | EventNexus |
|---|---|
| `Post(name, text)` | `PostNamedOf<string>(name, text)` |
| `Post<T>(name, payload)` with an interface | `PostNamedOf<T>(name, payload)` |
| `Post<T>(payload)` with a GUID-bearing interface | `PostGuidOf<T>(payload)` |
| `SubscribeMethod<T>` | `SubscribeNamedOf<T>` for a named payload or `SubscribeGuidOf<T>` for the GUID route |
| `SubscribeAttribute` and `Subscribe(object)` | `maxSubscribeAttribute` and `AutoSubscribe` |

For a signal with no payload, pair `PostNamed` with `SubscribeNamed`. Use `Post<T>` and `Subscribe<T>` for Delphi values routed by type.

## NX Horizon to EventNexus mapping

| NX Horizon | EventNexus |
|---|---|
| `Post<T>(event)` | `Post<T>(event)` |
| `Subscribe<T>(delivery, observer)` | `Subscribe<T>(observer, delivery)` |
| `Sync` and `Async` | `Posting` and `Async` |
| `MainAsync` and `MainSync` | Check the scheduler and main-thread policy before choosing `Main`. There is no separate blocking main-thread delivery mode. |
| `WaitAndUnsubscribe(subscription)` | `subscription.WaitAndUnsubscribe(timeoutMs)` returns whether the receiver has finished running that subscription. |

EventNexus chooses delivery when subscribing. For a call site using Horizon's `Send<T>` override, move that choice to the receiver or separate the routes. Configure sticky replay, coalescing and queue policies on the EventNexus topic as needed.

## Mailbox delivery migration

Use mailbox delivery when a receiver must execute on its own thread or cooperative loop instead of on the posting thread, main thread, or shared async scheduler.

- Choose `Main` when we specifically need the UI/main thread.
- Choose `Async` when any worker thread is acceptable and the scheduler owns execution.
- Choose `Background` when we want main-thread callers to hop to async but non-main callers to stay inline.
- Choose mailbox delivery when the receiver owns its own thread affinity and is prepared to pump that mailbox itself.

Mailbox API mapping:

| Need | EventNexus mailbox API |
|---|---|
| Typed receiver-owned delivery | `SubscribeIn<T>(aMailbox, ...)` |
| Exact named receiver-owned delivery | `SubscribeNamedIn(aName, aMailbox, ...)` |
| Named typed receiver-owned delivery | `SubscribeNamedOfIn<T>(aName, aMailbox, ...)` |
| GUID typed receiver-owned delivery | `SubscribeGuidOfIn<T>(aMailbox, ...)` |

Mailbox migration rules:

- Create `TmaxMailbox` on the receiver thread and keep pumping it from that same thread.
- Mailbox overflow is receiver-local final handoff policy on `TmaxMailboxPolicy`; it is not inherited from topic `SetPolicy*` or `maxSetQueuePreset*`.
- Mailbox coalescing is a receiver-side option on payload-carrying mailbox subscriptions and is separate from topic-level coalescing.
- `Clear` purges bus-owned queued mailbox work, while mailbox policy and mailbox ownership remain intact.
- `Close(True)` rejects future enqueue and discards pending mailbox items; `Close(False)` preserves pending items but still rejects future enqueue.
- The current implementation is portable-only; no specialized mailbox implementation is enabled today because benchmark evidence has not justified it.

Recommended samples:

- `samples/MailboxWorkerSample.dpr` for the basic worker-loop pattern.
- `samples/MailboxWorkerIntegrationSample.dpr` for the realistic worker/control/progress pattern where one side owns a mailbox for commands and the caller owns another mailbox for progress/results.
- `samples/MailboxTopicFamiliesSample.dpr` for the full mailbox subscribe family.
- `samples/MailboxClearShutdownSample.dpr` for `Clear`, `Close(True)`, and `Close(False)`.
- `samples/MailboxLatestWinsSample.dpr` and `samples/MailboxOverflowSample.dpr` for queue-shaping behavior.

## Main delivery policy migration

If old code assumes UI-thread marshaling always exists, set explicit policy for console/service workloads:

```pascal
maxSetMainThreadPolicy(TmaxMainThreadPolicy.Strict);
// or DegradeToAsync / DegradeToPosting
```

Behavior when posting `Main` from non-main thread in console context:

- `Strict`: raises `EmaxMainThreadRequired`.
- `DegradeToAsync`: schedules on async executor.
- `DegradeToPosting`: executes inline on posting thread.

## Queue preset migration

If old code relied on implicit queue behavior, configure preset defaults once:

```pascal
maxSetQueuePresetNamed('orders.state', TmaxQueuePreset.State);
maxSetQueuePresetForType(TypeInfo(TOrderPlaced), TmaxQueuePreset.Action);
maxSetQueuePresetGuid(StringToGUID('{00000000-0000-0000-0000-000000000000}'), TmaxQueuePreset.ControlPlane);
```

Explicit per-topic `SetPolicy*` overrides presets.

## Test migration to DUnitX

- Build: `./build-tests.sh`
- Build + run: `./build-and-run-tests.sh`
- Runner: `tests/MaxEventNexusTests.exe`

For focused checks and prerequisites, see the [test guide](tests/readme.md).
