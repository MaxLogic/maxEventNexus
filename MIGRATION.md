# Migrating to EventNexus

## Upgrading an existing application

Rebuild every consumer of `ImaxSubscription`, including packages. Its interface ID changed when we added `WaitAndUnsubscribe(aTimeoutMs: Cardinal): Boolean`. Custom implementations must provide the new method.

Check topic names that rely on locale-specific comparisons. Exact names, wildcard prefixes, attributed handlers, policies and metrics now use the same ordinal ignore-case rules. For example, `łodz` and `ŁODZ` share a topic, but `straße` and `STRASSE` are distinct. Metric and trace names use uppercase UTF-16 code units. Mailbox coalescing keys still distinguish `K` from `k`.

Check handlers that share state across `Async` subscribers on the same topic. Each `Async` payload subscriber now has its own ordered queue and runs in parallel with other subscribers on that topic, so shared state needs its own lock. If one subscriber does not need post order and can run several callbacks at once, use `TmaxDelivery.Parallel`.

Check attributed receivers on sticky topics. `AutoSubscribe` payload methods now receive the retained sticky value during registration instead of waiting for the next post, and registration rejects open-array parameters and non-default calling conventions with `EmaxInvalidSubscription`.

If you used `maxAsBus` or cast an interface to a concrete class, switch to `maxBusObj(lBus)`. Keep `lBus: ImaxBus` alive for as long as you use the returned `TmaxBus`. Use `maxBusObj` without an argument for the shared bus. Delphi 12 requires generic methods such as `Post<T>` to live on the [class](docs/decisions/ADR-0002-delphi-interface-bridge.md).

### Receiver lifetime

An ordinary `Unsubscribe` prevents new calls. A callback already in progress can still use the receiver. If you previously freed a form immediately after unsubscribing, check whether a worker can still be inside a handler.

1. Stop producers such as maxCron. Call `Unsubscribe` on all the receiver's handles.
2. Keep the receiver and bus alive while calling `WaitAndUnsubscribe(5000)` on each handle. A zero timeout polls. A timeout or a wait from inside the same handler returns `False`. Retry from outside the handler.
3. Free the receiver only after every wait succeeds. Waiting never pumps main-thread or mailbox work. Avoid waiting on a thread needed by a running handler.

`AutoUnsubscribe` cannot wait. When callbacks can overlap teardown, replace `AutoSubscribe` with [`AutoSubscribeWaitable`](README.md#receiver-shutdown) and keep the returned handle until the wait succeeds. Weak object-method tracking skips destroyed targets. The `SubscribeStrong*` overloads skip that check and leave lifetime management to you.

## Migrating from iPub

These mappings use the [pinned comparison sources](bench/readme.md#benchmark-prerequisites). Use the same payload type on both sides of each EventNexus route.

| iPub | EventNexus |
|---|---|
| `Post(name, text)` | `PostNamedOf<string>(name, text)` |
| `Post<T>(name, payload)` with an interface | `PostNamedOf<T>(name, payload)` |
| `Post<T>(payload)` with a GUID-bearing interface | `PostGuidOf<T>(payload)` |
| `SubscribeMethod<T>` | `SubscribeNamedOf<T>` for a named payload or `SubscribeGuidOf<T>` for the GUID route |
| `SubscribeAttribute` and `Subscribe(object)` | `maxSubscribeAttribute` and `AutoSubscribe` |

For a signal with no payload, pair `PostNamed` with `SubscribeNamed`. Use `Post<T>` and `Subscribe<T>` for Delphi values routed by type.

## Migrating from NX Horizon

| NX Horizon | EventNexus |
|---|---|
| `Post<T>(event)` | `Post<T>(event)` |
| `Subscribe<T>(delivery, observer)` | `Subscribe<T>(observer, delivery)` |
| `Sync` and `Async` | `Posting` and `Async` |
| `MainAsync` and `MainSync` | Check the scheduler and main-thread policy before choosing `Main`. There is no separate blocking main-thread delivery mode. |
| `WaitAndUnsubscribe(subscription)` | `subscription.WaitAndUnsubscribe(timeoutMs)` returns whether the receiver has finished running that subscription. |

EventNexus chooses delivery when subscribing. If a publisher uses Horizon's `Send<T>` override, move that choice to the receiver or separate the routes. Configure sticky replay, coalescing and queue policies on the EventNexus topic as needed.

## Choosing a delivery mode

Use `Posting` for inline work, `Async` for ordered scheduler delivery per subscriber and `Parallel` when one subscriber can handle several events at once without order guarantees. `Background` schedules work from the main thread and runs inline on a worker. For a VCL receiver, initialize the bus on the UI thread and subscribe with `Main`.

Check console applications that assume `Main` always switches threads. When a worker posts in a console application, the default `DegradeToPosting` policy can run the handler on that worker. Choose `DegradeToAsync` to schedule it or call `maxSetMainThreadPolicy(TmaxMainThreadPolicy.Strict)` to surface a failed main-thread request.

### Moving a receiver to a mailbox

Create `TmaxMailbox` on the receiving thread, keep the subscription handle and pump the mailbox on that same thread. The publisher keeps its existing `Post*` calls.

| Existing subscription | Mailbox subscription |
| --- | --- |
| `Subscribe<T>` | `SubscribeIn<T>(mailbox, handler)` |
| `SubscribeNamed` | `SubscribeNamedIn(name, mailbox, handler)` |
| `SubscribeNamedOf<T>` | `SubscribeNamedOfIn<T>(name, mailbox, handler)` |
| `SubscribeGuidOf<T>` | `SubscribeGuidOfIn<T>(mailbox, handler)` |

A bounded topic can still feed an unbounded mailbox. Set `TmaxMailboxPolicy` separately to limit the receiver's backlog. To collapse progress updates for just one subscriber, pass a key function to its mailbox subscription. [MailboxLatestWinsSample](samples/MailboxLatestWinsSample.dpr) shows how replacement affects queue order.

On shutdown, `Close(False)` lets the receiver finish pending work. `Close(True)` discards it. Both reject new arrivals. `Clear` on the bus removes only that bus's pending items from a shared mailbox.

## Queue settings and posting results

If your code calls `Clear` to switch jobs or sessions, check which settings should carry over. The bus preserves explicit policies, sticky enablement, coalescing rules and presets. It discards cached values and pending work.

An explicit `SetPolicyNamed` overrides the name preset. A named payload with no name preset inherits its type preset. Changing a preset affects existing topics that still inherit it. See [queue policies](README.md#queue-policies) for limits and overflow behavior.

If you need to distinguish a missing topic from a rejected post, use [`PostResult*`](README.md#posting-results-and-errors). A missing topic returns `NoTopic`, while `TryPost*` treats it as success. Even an existing topic can have no live subscribers. Use an explicit reply event if the caller needs confirmation that a receiver finished.

Run the [DUnitX suite](tests/readme.md) after porting, especially the shutdown and mailbox tests.
