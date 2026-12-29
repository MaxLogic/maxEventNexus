# EventNexus

EventNexus is an in-process event bus for Delphi 12+. It routes typed, named and GUID events to inline handlers, schedulers and receiver-owned mailboxes.

## What's new

- [Schedule recurring named posts](#recurring-posts-with-maxcron) with the optional maxCron bridge.
- A subscription can now wait for running handlers during [receiver shutdown](#receiver-shutdown).
- Independent buses can share a coalescing mailbox without replacing one another's events.
- Concurrent GUID posts keep the correct topic. Clearing a bus cancels deferred work that has yet to start.
- Queue pressure, coalescing and aggregate errors now apply to attributed payload receivers. Accepted posts keep draining after a handler fails.
- [Named routing and metrics measurements](bench/readme.md#named-routing-measurements) cover wildcard misses and first posts to many distinct names.
- [Diagnostics](#metrics) isolate observer failures. Invocation traces include direct and mailbox handlers.
- [Weak receiver tracking](#object-method-lifetime-modes) now works on Delphi 12 Linux64 with supported VMT page permissions.
- See the [change log](CHANGELOG.md) for all changes.

## Receiver shutdown

Keep the bus and receiver alive while stopping a subscription. Call
`if Sub.WaitAndUnsubscribe(5000) then Receiver.Free` when this is the receiver's
only subscription. For multiple subscriptions, unsubscribe all first and wait
for each one before freeing the receiver. A timeout leaves the subscription
inactive. Keep the receiver alive and retry. A zero timeout only checks progress.

`Unsubscribe` and releasing the handle still return without waiting for handlers.
Attribute-based AutoSubscribe returns no handle. AutoUnsubscribe cancels pending
calls but cannot wait for an executing method. Use explicit subscriptions when
you need to wait before freeing a receiver.

Queued callbacks, sticky replays and mailbox items skip inactive subscriptions.
Waiting never pumps main-thread or mailbox work. A handler waiting for itself,
even through a nested post, gets `False` immediately. Avoid blocking a thread
that an active callback needs. Rebuild consumers for the new `ImaxSubscription` IID.

## Earlier changes (2026-04-17)

- Added and documented the full mailbox delivery family: typed `SubscribeIn<T>`, exact named `SubscribeNamedIn`, named typed `SubscribeNamedOfIn<T>`, and GUID typed `SubscribeGuidOfIn<T>`.
- Added maintained mailbox samples for mixed topic families, mailbox coalescing, mailbox overflow, and `Clear` / `Close(True)` / `Close(False)` lifecycle boundaries.
- Added `MailboxWorkerIntegrationSample` as the realistic worker/control/progress mailbox sample: named job commands into a worker mailbox, typed progress/results back to the caller mailbox, and exact named shutdown.
- Added mailbox-owned overflow policy (`TmaxMailboxPolicy`) with `MailboxDropNewest`, `MailboxDropOldest`, `MailboxBlock`, and `MailboxDeadline`, plus benchmarked/documented portable-only specialization status.
- Refreshed the published isolated-process benchmark snapshot for Win32/Win64 async and posting profiles, and stabilized the framework benchmark smoke path around the final `SchedulerCompare` contract.
- `Clear` now stays a runtime reset: explicit queue policies and coalescing configuration survive, while queued/pending runtime state is still dropped.
- `PostResult<T>`, `PostResultNamedOf<T>`, and `PostResultGuidOf<T>` now report live `AutoSubscribe` handlers as real receivers instead of returning `NoTopic`.
- Deferred-only `AutoSubscribe` handlers now make `PostResult<T>`, `PostResultNamedOf<T>`, and `PostResultGuidOf<T>` return `Queued` instead of misreporting `DispatchedInline`, with `Main`/`Background` decided from the actual runtime context.
- Named-of topics now resolve queue presets as explicit `SetPolicyNamed(name, ...)` policy, then name preset, then type preset, then `Unspecified`; type-preset changes also reapply to existing implicit named-of topics.
- `bench/BenchHarness` now uses the supported `TmaxBus` / `maxBusObj(...)` bridge contract and has a maintained `bench/BenchHarness.dproj` build path.
- Runtime/public units are now fully Delphi-only; remaining non-Delphi conditionals were removed from adapter/facade scheduler paths.
- Tests run through DUnitX (`tests/MaxEventNexusTests.dpr`) with compatibility support for published-method legacy suites.
- Delphi AutoSubscribe one-parameter attributed handlers now bind correctly for typed, named, and GUID topics.
- Test/CI scripts enforce diagnostics policy (`build/diagnostics-policy.regex`) so untriaged warnings/hints fail the build.
- Async benchmark profile is stabilized (bounded queue/in-flight guards + scheduler submission fallbacks), with CSV contract rows remaining `status=ok`.
- Sample and benchmark projects now carry explicit unit search paths for shared foundation units in group builds.
- Queue policy preset defaults/overrides and lock-free posting behavior are documented for typed, named, and GUID topics.
- Added delayed posting APIs (`PostDelayed*`) with cancel/pending handle semantics.
- Reduced static-analysis top debt again (`C101=20`, `C103=14`) with test-fixture refactors and no public API changes.
- Hardened delayed-posting edge coverage: zero-delay dispatch/metrics/cancel semantics and deterministic long-delay pending/cancel behavior.
- Added optional strong object-method subscriptions (`SubscribeStrong<T>`, `SubscribeNamedOfStrong<T>`, `SubscribeGuidOfStrong<T>`) for callers that guarantee subscriber lifetime and want to skip weak-liveness tracking overhead.

## Start Here

- New to the library: read `Core API shape on Delphi`, then `Delivery modes and main-thread policy`, then `Mailbox delivery`.
- Migrating from older code: use `MIGRATION.md`.
- Looking for runnable examples first: use `samples/readme.md`.
- Maintainers can find the contract and architecture in the private project notes.

## Docs Map

- `README.md`: the fastest product overview, current API shape, and maintained sample map.
- `MIGRATION.md`: "old pattern to current EventNexus pattern" guidance.
- The [test guide](tests/readme.md) describes the regression suite and local verification.
- The [change log](CHANGELOG.md) records runtime and operations changes.
- `samples/readme.md`: sample-by-sample guidance and suggested reading order.
- `bench/readme.md`: benchmark entry points, profiles, and interpretation notes.

## Performance and Scope Snapshot (2026-03-21)

The cross-library benchmark uses a deliberately small common surface (`subscribe + post`) across EventNexus, iPub, and EventHorizon.
So raw speed numbers below do not include advanced features such as delayed posting, queue policies, tracing, or sticky/coalescing behavior.

Method:

- Tool: `bench/SchedulerCompare.exe` with `bench/run-framework-isolated.sh`
- Isolated-process medians (fresh process per sample)
- Async profile: `--events=2000 --consumers=2 --runs=1 --delivery=async --max-inflight=0`
- Posting profile: `--events=2000 --consumers=2 --runs=1 --delivery=posting --max-inflight=0`
- Successful samples per framework: `5` (retry budget `max-attempts=10`)
- Platform lanes: Win32 and Win64

Median async framework results (Win32):

| Framework | Median avg us | Median throughput evt/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 31003 | 129019 | 5 | 9 |
| EventNexus(TTask-strong) | 18856 | 212134 | 5 | 5 |
| iPub | 16493 | 242527 | 5 | 5 |
| EventHorizon | 16267 | 245896 | 5 | 5 |

Median async framework results (Win64):

| Framework | Median avg us | Median throughput evt/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 35768 | 111831 | 5 | 5 |
| EventNexus(TTask-strong) | 23531 | 169988 | 5 | 6 |
| iPub | 9431 | 424133 | 5 | 5 |
| EventHorizon | 27335 | 146332 | 5 | 5 |

Median posting framework results (Win32):

| Framework | Median avg us | Median throughput evt/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 856 | 4672897 | 5 | 5 |
| EventNexus(TTask-strong) | 783 | 5108556 | 5 | 5 |
| iPub | 644 | 6211180 | 5 | 5 |
| EventHorizon | 1687 | 2371072 | 5 | 5 |

Median posting framework results (Win64):

| Framework | Median avg us | Median throughput evt/s | Successful samples | Attempts |
|---|---:|---:|---:|---:|
| EventNexus(TTask-weak) | 996 | 4016064 | 5 | 5 |
| EventNexus(TTask-strong) | 761 | 5256241 | 5 | 5 |
| iPub | 608 | 6578947 | 5 | 5 |
| EventHorizon | 1693 | 2362669 | 5 | 5 |

Interpretation:

- Win32 async: EventHorizon and iPub lead this run set; EventNexus strong is third, while EventNexus weak needed several retries before producing five successful samples.
- Win64 async: iPub leads, EventNexus strong is second, EventHorizon is third, and EventNexus weak is fourth; EventNexus strong needed one retry to complete the sample set.
- Posting lanes: iPub leads both lanes, EventNexus strong is second in both lanes, EventNexus weak is third, and EventHorizon is slowest.
- RawThread is intentionally absent from the cross-framework tables: those rows keep EventNexus on the same `subscribe + post` TTask-backed surface as the comparison libraries, while RawThread remains our dedicated-thread non-pool scheduler when we want isolation from the Delphi thread pool.

Feature scope beyond baseline pub/sub:

- The benchmark surface is minimal (`subscribe/post`), but the runtime surface is broader:
  typed topics, named topics, GUID topics, 4 delivery modes, main-thread fallback policy, sticky cache, topic coalescing, mailbox delivery, mailbox coalescing, topic queue overflow policies, mailbox-owned overflow policies, queue presets, delayed posting with cancel/pending handle, `TryPost*` and `PostResult*`, metrics snapshots/callbacks, wildcard named subscriptions, bulk dispatch APIs, dispatch tracing hooks, and weak/strong object-method subscription modes.

## Core API shape on Delphi

Delphi does not allow generic methods on interfaces (`E2535`), so the public API is split:

- `ImaxBus` / `ImaxBusAdvanced` / `ImaxBusQueues` / `ImaxBusMetrics` expose non-generic named operations.
- `TmaxBus` exposes generic typed/named/GUID methods.
- Typed bridge `maxBusObj(...)` gives access to `TmaxBus` when we start from an interface.

### Isolated bus lifetime

Keep an `ImaxBus` reference while calling the bus or using its `maxBusObj` bridge.
Pending scheduler and mailbox entries do not keep an isolated bus alive. When
destruction starts, subscription handles become inactive, delayed handles stop
being pending and queued callbacks are skipped. The scheduler or mailbox releases
the captured payload when it discards or processes the entry. Use `Clear` first
to purge pending mailbox items immediately.

An admitted asynchronous or mailbox callback holds the interface-owned bus
through completion. For a manually owned `TmaxBus`, call `Free` from outside
its callbacks after callers have stopped. It waits for admitted work. Avoid
capturing a strong reference to the bus in its own subscriptions.
A callback entering during the final interface release can also delay teardown.
Keep callbacks independent of the thread releasing the last reference.

### Interface-first example (named topic)

```pascal
uses
  maxLogic.EventNexus.Core;

var
  lBus: ImaxBus;
  lSub: ImaxSubscription;
begin
  lBus := maxBus;
  lSub := lBus.SubscribeNamed('ping',
    procedure
    begin
      Writeln('pong');
    end,
    TmaxDelivery.Posting);

  lBus.PostNamed('ping');
  lSub := nil; // auto-unsubscribe
end;
```

### Generic example (typed topic)

```pascal
uses
  maxLogic.EventNexus, maxLogic.EventNexus.Core;

type
  TOrderPlaced = record
    Id: Integer;
  end;

var
  lBus: TmaxBus;
  lSub: ImaxSubscription;
begin
  lBus := maxBusObj;
  lSub := lBus.Subscribe<TOrderPlaced>(
    procedure(const aEvent: TOrderPlaced)
    begin
      Writeln(aEvent.Id);
    end,
    TmaxDelivery.Posting);

  lBus.Post<TOrderPlaced>(Default(TOrderPlaced));
  lSub := nil;
end;
```

## Delivery modes and main-thread policy

`TmaxDelivery` values:

- `Posting`: inline on the caller thread.
- `Main`: marshaled to main/UI thread when available.
- `Async`: queued via configured scheduler.
- `Background`: async when called on main thread, otherwise inline.

For console/service contexts where `Main` cannot marshal to a UI loop, configure fallback behavior:

```pascal
maxSetMainThreadPolicy(TmaxMainThreadPolicy.DegradeToPosting);
// or DegradeToAsync / Strict
```

Policy behavior:

- `Strict`: raises `EmaxMainThreadRequired`.
- `DegradeToAsync`: reroutes `Main` delivery to scheduler async path.
- `DegradeToPosting`: runs handler on posting thread.

## Recurring posts with maxCron

The optional [CronSample](samples/CronSample.dpr) uses maxCron 2.3 (tested
with 9f71611). Set the environment variable `MaxCronRoot` to the directory
containing `maxCron.pas`. The sample defaults to `..\..\maxCron\maxCron`
relative to its project file. Ordinary EventNexus projects need no maxCron units.

```bat
build-delphi.bat samples\CronSample.dproj -config Release -platform Win32
samples\CronSample.exe
```

Add `maxLogic.EventNexus.Cron` to your project, then bind the schedule to a bus.

```pascal
lCron.DefaultInvokeMode := imThread; // Console or service without a UI pump
lCron.AddInterval('poll', 500, CronPost(lBus, 'jobs.poll')).Run;
lCron.Add('nightly', '0 2 * * *', CronPost(lBus, 'jobs.nightly')).Run;
```

The callback retains the supplied bus and posts on the maxCron callback thread.
Subscribers choose their normal EventNexus delivery mode. Use a mailbox or Main
for thread-affine work. Keep subscription handles alive. Stop individual events
with `Stop`. From outside callbacks, check that `Shutdown(5000, spWait)` succeeds
before freeing the scheduler. Then drain or discard pending bus work and stop
receivers. Scheduler shutdown alone does not drain EventNexus queues.

## Delayed posting

Use delayed post APIs when event delivery should happen later:

```pascal
var
  lBus: TmaxBus;
  lDelayed: ImaxDelayedPost;
begin
  lBus := maxBusObj;
  lDelayed := lBus.PostDelayed<Integer>(42, 30000); // 30 seconds
  // lDelayed.Cancel;
end;
```

Timing note:

- `PostDelayed*` delay values are configured in milliseconds.
- Scheduler/coalescing internals use microsecond request units, but on current Delphi/Windows backends those requests are best-effort and may round up to the nearest supported timer resolution.
- `0` remains immediate-eligible; any positive delay remains delayed.
- Delayed-post failures stay on the async path: install `maxSetAsyncErrorHandler(...)` if we need to observe them.
- Without an async error hook, a delayed handler failure is swallowed after the delayed execution path and is not synchronously re-raised to the original `PostDelayed*` caller.

## Queue policies

Named topics use Foundation's `TFastCaseAwareComparer.OrdinalIgnoreCase` for exact and wildcard delivery, typed payloads, attributed handlers, sticky settings, queue policies and statistics. For example, posting `ŁODZ` reaches both `łodz` and `ł*` and updates the same counters. Matching folds individual UTF-16 code units without locale rules, Unicode normalization or multi-character expansions. Existing applications that depend on locale-specific matches should check their topic names. Mailbox coalescing keys remain case-sensitive.

`PostResultNamed` selects the exact subscribers first, then matching wildcards by longest prefix and registration order. A miss without a sticky setting or existing topic returns `NoTopic`. A busy topic returns `Queued` when it admits the post. An accepted mailbox handoff also reports `Queued`. If every effective receiver rejects inline, the result is `Dropped`. A later mailbox rejection during deferred delivery appears in the drop counters.

The queue continues to drain accepted work after a synchronous handler fails. The caller draining the queue receives the aggregate error after the drain. A positive coalescing window still waits when the scheduler rejects the timer request.

### Limits and presets

Per-topic policy (`TmaxQueuePolicy`) controls bounded queue behavior:

- `MaxDepth = 0` means unbounded.
- `Overflow = DropNewest | DropOldest | Block | Deadline`.
- `DeadlineUs` is used by `Deadline` overflow mode.

Set explicit policy:

```pascal
var
  lQueues: ImaxBusQueues;
  lPolicy: TmaxQueuePolicy;
begin
  lQueues := maxBus as ImaxBusQueues;
  lPolicy.MaxDepth := 256;
  lPolicy.Overflow := TmaxOverflow.DropOldest;
  lPolicy.DeadlineUs := 0;
  lQueues.SetPolicyNamed('orders.state', lPolicy);
end;
```

Preset defaults (`TmaxQueuePreset`) apply only when no explicit policy exists:

| Preset | MaxDepth | Overflow | DeadlineUs |
|---|---:|---|---:|
| `State` | 256 | `DropOldest` | 0 |
| `Action` | 1024 | `Deadline` | 2000 |
| `ControlPlane` | 1 | `Block` | 0 |
| `Unspecified` | 0 | `DropNewest` | 0 |

Configure presets:

```pascal
maxSetQueuePresetNamed('orders.state', TmaxQueuePreset.State);
maxSetQueuePresetForType(TypeInfo(TOrderPlaced), TmaxQueuePreset.Action);
maxSetQueuePresetGuid(StringToGUID('{00000000-0000-0000-0000-000000000000}'), TmaxQueuePreset.ControlPlane);
```

For named-of topics (`SubscribeNamedOf<T>` / `PostNamedOf<T>`), implicit queue policy precedence is:

- explicit `SetPolicyNamed(aName, ...)`
- `maxSetQueuePresetNamed(aName, ...)`
- `maxSetQueuePresetForType(TypeInfo(T), ...)`
- `Unspecified`

That means a type preset now acts as the fallback default for named-of topics when no name-specific preset exists, and preset updates reapply to already-created named-of topics while they still use implicit policy.

## Sticky and coalescing

- Sticky: `EnableSticky<T>(True)` / `EnableStickyNamed(...)` caches latest event. If the scheduler rejects a replay, the subscription stays active. The topic counts the failure and reports it to the async error hook when installed.
- Coalescing: `EnableCoalesceOf<T>(...)`, `EnableCoalesceNamedOf<T>(...)`, `EnableCoalesceGuidOf<T>(...)` keeps latest value per key per window.
- Changing the selector or window cancels pending keys. The next post starts a fresh window.
- A `0` coalesce window still flushes on a deferred scheduler turn so one posting burst can settle to the latest value instead of racing an inline flush.
- Mailbox coalescing is a separate receiver-side layer on payload-carrying mailbox subscriptions: it keeps the latest pending item per `(subscription, mailbox key)` while unrelated keys keep FIFO order.

`Clear` stays a runtime reset, not a durable-config wipe:

- `Clear` drops subscriptions, queued work, sticky cached values, pending coalesce batches, and delayed posts scheduled before the clear boundary. It does not wait for running handlers.
- `Clear` preserves sticky enablement, explicit per-topic queue policies, queue presets, coalescing selectors/windows, scheduler identity, and bus main-thread identity.

## Mailbox delivery

Mailbox delivery adds a receiver-owned execution context without introducing a platform-specific message loop.

- Create `ImaxMailbox` / `TmaxMailbox` on the receiver thread.
- Subscribe through `TmaxBus.SubscribeIn<T>(...)`, `SubscribeNamedIn(...)`, `SubscribeNamedOfIn<T>(...)`, or `SubscribeGuidOfIn<T>(...)`.
- Post from any other thread as usual.
- Pump the mailbox on the receiver thread so queued handlers execute there.

Baseline mailbox semantics:

- Cooperative pumping: the receiver thread must call `PumpOne(...)` or `PumpAll`.
- Owner-thread enforcement: `PumpOne` and `PumpAll` fail fast on the wrong thread.
- FIFO per mailbox.
- Default mailbox policy is unbounded, but mailbox overflow is configurable per mailbox through `TmaxMailboxPolicy` with `MailboxDropNewest`, `MailboxDropOldest`, `MailboxBlock`, and `MailboxDeadline`.
- Mailbox overflow is receiver-local final handoff policy; it is not inherited from topic queue policies or queue presets.
- Mailbox coalescing is receiver-side and distinct from topic coalescing.
- `Clear` purges queued mailbox work owned by the bus.
- `Close(True)` rejects future enqueue and discards queued-but-not-dequeued items.
- No specialized mailbox implementation ships today; the portable mailbox remains the only maintained path until benchmark thresholds justify a platform-specific version.

Typical patterns:

```pascal
var
  lBusObj: TmaxBus;
  lMailbox: ImaxMailbox;
  lSub: ImaxSubscription;
begin
  lBusObj := maxBusObj(maxBus);
  lMailbox := TmaxMailbox.Create;
  lSub := lBusObj.SubscribeIn<Integer>(lMailbox,
    procedure(const aValue: Integer)
    begin
      Writeln(aValue);
    end);

  while not Terminated do
    lMailbox.PumpOne(100); // Recheck the worker stop flag periodically.
  lSub.Unsubscribe;
end;
```

See `samples/MailboxWorkerSample.dpr` for the basic worker-thread pattern, `samples/MailboxTopicFamiliesSample.dpr` for the full mailbox subscribe family, `samples/MailboxClearShutdownSample.dpr` for `Clear` / `Close(True)` / `Close(False)`, `samples/MailboxLatestWinsSample.dpr` for mailbox coalescing, and `samples/MailboxOverflowSample.dpr` for mailbox overflow.

Maintained mailbox sample guide:

- `MailboxWorkerSample.dpr`: the minimal owner-thread worker pattern (`PumpOne(cMaxWaitInfinite)`).
- `MailboxWorkerIntegrationSample.dpr`: a realistic worker flow with named job commands into the worker mailbox, typed progress/results back to the caller mailbox, and an exact named stop command.
- `MailboxTopicFamiliesSample.dpr`: one mailbox handling typed, exact named, named-of, and GUID mailbox subscriptions together.
- `MailboxLatestWinsSample.dpr`: receiver-side mailbox coalescing on payload-carrying subscriptions.
- `MailboxOverflowSample.dpr`: bounded-mailbox overflow with `MailboxDropNewest`.
- `MailboxClearShutdownSample.dpr`: `Clear`, `Close(True)`, and `Close(False)` lifecycle boundaries.

## Scheduling adapters

`IEventNexusScheduler` implementations shipped in this repo:

- `maxLogic.EventNexus.Threading.MaxAsync` (recommended default)
- `maxLogic.EventNexus.Threading.RawThread` (threading fallback)
- `maxLogic.EventNexus.Threading.TTask`

Recommendation:

- Default to `MaxAsync` for lowest async latency and highest throughput on current Delphi targets.
- Use `RawThread` when you want the scheduler to bypass the Delphi thread pool and run async/delayed work on dedicated `TThread` instances.
- Use `TTask` when you explicitly want RTL-native scheduling semantics.
- `MaxAsync` preserves async/delayed semantics on backend submission failure by falling back to dedicated-thread execution before any final inline safety net.

Delay-resolution note:

- `RunDelayed(aDelayUs)` is a best-effort request, not a promise of exact microsecond wake-up precision.
- Shipped adapters preserve the semantic distinction between `0` and positive delay values; positive delays may round up to backend timer granularity.

## Object-method lifetime modes

- `Subscribe<T>(objproc)`, `SubscribeNamedOf<T>(objproc)`, and `SubscribeGuidOf<T>(objproc)` use weak-target liveness tracking by default.
- `SubscribeStrong<T>`, `SubscribeNamedOfStrong<T>`, and `SubscribeGuidOfStrong<T>` intentionally skip weak-target checks for callers that can guarantee subscriber lifetime through unsubscribe/release.
- Use the strong variants only when we fully control the subscriber lifetime and want to skip weak-liveness overhead.

On Delphi 12 Linux64 the weak receiver and mailbox registry reads
`/proc/self/maps` and uses `mprotect` to update a private, non-executable
virtual method table page when necessary. It restores the original protection.
Registration raises if safe tracking is unavailable. Use
`tests/PlatformLifetimeProbe.dpr` for the native Linux smoke test covering a
live receiver, a destroyed receiver and owner-thread mailbox delivery.

Inject at runtime:

```pascal
uses
  maxLogic.EventNexus.Core, maxLogic.EventNexus.Threading.MaxAsync;

begin
  maxSetAsyncScheduler(CreateMaxAsyncScheduler);
end;
```

## Performance recommendation (memory manager)

For high-throughput workloads, we recommend using FastMM5 as the process memory manager.
EventNexus dispatch paths make heavy use of closures/managed values under async delivery, and FastMM5 usually reduces allocator contention and latency jitter versus the default RTL manager.

- FastMM5 project: https://github.com/pleriche/FastMM5
- Integration: add `FastMM5` as the first unit in the `.dpr` `uses` list.
- Licensing: FastMM5 supports both GPL and commercial licensing.

## Metrics

Use `GetStatsNamed` for one name, including its payload types, and `GetTotals` for the whole bus. A snapshot retains its topic list while counters can continue to change.

Use the maxSet functions for concurrent scheduler and callback changes.
An invocation already in progress can finish on the previous instance. Direct
access to the legacy callback variables requires external synchronization.
A custom scheduler can receive its final release on its own worker. In that
case, hand off any blocking worker shutdown to another thread.

Trace and metric callbacks run outside topic monitors. If either raises, the
bus increments `maxObserverFailureCount` and calls the async error handler when
installed. A failing error handler increments the same process-wide counter.
Delivery continues and subscriber exceptions keep their original details.
Each callback suppresses recursive calls to itself on the same thread.

Install callback + throttle interval:

```pascal
maxSetMetricSampleInterval(250);
maxSetMetricCallback(
  procedure(const aName: string; const aStats: TmaxTopicStats)
  begin
    // lightweight snapshot
  end);
```

## Dispatch tracing

- Mailbox callbacks report `Posting` on the pumping thread. Cancelled items emit no invocation events. A token identifies a subscription within its registry. An index of -1 means no snapshot position is available.
- `maxSetDispatchTrace` emits `TraceEnqueue`, `TraceInvokeStart`, `TraceInvokeEnd`, and `TraceInvokeError`.
- `TraceEnqueue` is a topic-queue signal, not a per-subscriber delivery report. Its `Delivery` value reflects topic-level queue semantics and is currently emitted as `Posting`.
- `TraceInvoke*` events are per-invocation and carry the subscriber delivery mode actually used for that handler.

## MaxLogicFoundation updates

Before merging or syncing EventNexus, check that `lib/MaxLogicFoundation` points to the latest commit on MaxLogicFoundation's `main` branch. Renovate also checks this submodule for updates.

To refresh the dependency from a clean checkout, run these commands from the repository root.

```sh
git submodule update --init --remote --checkout -- lib/MaxLogicFoundation
git -C lib/MaxLogicFoundation submodule update --init --recursive
git diff --submodule=log -- lib/MaxLogicFoundation
```

Review the changes, run the tests and quality checks below, and commit the updated submodule pointer. If validation fails, report the blocker and keep the last verified commit. For reproducible builds of an existing checkout, use `git submodule update --init --recursive`.

## Tests (DUnitX)

- Build tests: `./build-tests.sh`
- Build + run tests on Windows from WSL: `./build-and-run-tests.sh`
- Run the full native Linux64 suite from WSL with [`./build-and-run-tests-linux.sh`](tests/readme.md#native-linux64-in-wsl).
- Stress runner: `./run-stress.sh`
- Binary: `tests/MaxEventNexusTests.exe`
- Coverage depth (current suite): the DUnitX compatibility fixture executes the active published-method regression suite from `tests/src`, including dedicated scheduler-contract coverage.
- Prepare the two [benchmark prerequisites](bench/readme.md#benchmark-prerequisites) before running default verification.
- Default verification also runs a lightweight `bench/SchedulerCompare` smoke profile plus a framework-only async smoke, and validates the documented benchmark CSV contract.
- Diagnostics policy gate: build scripts enforce `build/diagnostics-policy.regex` and fail on untriaged warnings/hints.
- API coverage proxy: `./build/report-api-test-coverage.sh --enforce-target` (target in `build/api-test-coverage-target.txt`, report in `build/analysis/test-api-coverage.md`).

DUnitX reports native tests individually. One additional test, `RunLegacySuite`, runs the legacy published methods together. The Linux runner cross-compiles with Delphi on Windows and executes the ELF binary in WSL. The [lifetime probe](tests/PlatformLifetimeProbe.dpr) remains available for a standalone smoke test.

## Docs

- `MIGRATION.md`
- `samples/readme.md`
- `tests/readme.md`
