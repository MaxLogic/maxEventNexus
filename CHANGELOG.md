# EventNexus Bus Changelog

## [Unreleased]

### Changed
- Keep a post when settings change and a competing handler fails. Prevent a newly registered callback from blocking on its own queue. (NEXUS-1212)
- Apply the current name and type presets to existing topics. A waiting producer uses the coalescing window in effect when the topic accepts its event. Report the actual delivery path in `PostResult`. (NEXUS-1212)
- Preserve post order across overlapping coalescing windows and key functions. Cancel waiting timers when the selector or window changes. (NEXUS-1212)
- Release cleared mailbox producers without evicting unrelated work or counting cancelled deliveries as drops. Apply sticky and coalescing settings to the same subscriber snapshot. (NEXUS-1212)
- Count successful deliveries even when a later callback is refused under strict main-thread policy. (NEXUS-1212)
- Keep the latest coalesced post per key. A full `Block` topic rejects a recursive post that would wait for its own handler to finish. (NEXUS-1212)
- Honor automatic receivers' parameter passing modes, including `const [ref]`. Reject open arrays and nondefault calling conventions at registration. (NEXUS-1212)
- Keep the subscriber identity and earlier errors when a strict `Main` refusal interrupts a nested or bulk post. (NEXUS-1212)
- Start the VCL sample without a form resource and stop its producer promptly on close. Report the correct default scheduler and let both mailbox worker samples exit if the caller stops early. (NEXUS-1212)
- Wake waiting producers when queue limits change. A rejected post no longer replaces the retained sticky value. Skipping a dead receiver no longer reports a dropped post. (NEXUS-1212)
- Keep the subscription handle when a sticky replay drains a failing post. Validate automatic subscriptions together and let a replay unsubscribe the whole group. (NEXUS-1212)
- Report each failed `Main` or `Background` callback once to the error hook, including during delayed posts, coalesced flushes and sticky replay. Keep earlier inline failures when a later delivery moves to another thread or strict main-thread policy refuses it. (NEXUS-1212)
- Skip cancelled mailbox entries when pumping. Release discarded events outside queue locks and keep `Clear` from using a mailbox during destruction. (NEXUS-1212)
- Stop queued callbacks when an isolated bus loses its last owner, release detached exact and wildcard signal handlers and restore weak receiver cleanup at shutdown. (NEXUS-1212)
- Let any number of events wait for a slow `Main` or `Background` handler. A few thousand waiting events could overflow the stack, which crashed the process or stopped `Main` and `Background` delivery of that topic for good. (NEXUS-1211)
- Keep the default scheduler running when its queue is full. Busy `Async` topics could make every worker wait for free space that only a worker can make, and all async delivery stopped. This happened within seconds under overload with 4 or 8 workers. (NEXUS-1210)
- Deliver a sticky value before later posts to subscribers of every delivery mode, not only `Async`. A subscriber that joined a busy topic could see the old value after a newer one. (NEXUS-1210)
- Deliver a sticky value even when the topic queue is full. The replay could get lost, replace a waiting event or block a handler that subscribed to its own topic. (NEXUS-1211)
- Flush coalesced events in the order of their latest posts. Events with different keys came out in random order. (NEXUS-1210)
- Keep a topic open when the destructor of a queued event fails. Later posts waited forever. (NEXUS-1210)
- Never run new handlers on two threads when `Clear` and a new subscription race with a post. A post that lost its claim to `Clear` could still pick up the new subscribers. (NEXUS-1206)
- Replay the retained event of a sticky topic to `AutoSubscribe` methods with a payload. They used to wait for the next post. A receiver on a sticky topic now gets one more call when it registers. (NEXUS-1209)
- Give every `Async` payload subscriber its own queue. It still gets events in post order and one at a time, but different subscribers of a topic now run in parallel. Handlers that share state across subscribers need their own lock. (NEXUS-1207)
- Add `TmaxDelivery.Parallel` for slow handlers that don't need the order. One subscriber can then handle several events at once. (NEXUS-1207)
- Treat payload methods from `AutoSubscribe` like explicit subscribers. `Async` methods keep their order, and one attributed method no longer slows down posts to every other topic. (NEXUS-1207)
- Deliver a sticky value before later posts when an `Async` subscriber joins. The replay could overlap or follow a newer event. (NEXUS-1207)
- Post to a busy async topic without 16 ms pauses. A thread that waited for the topic lock could sleep for a whole Windows timer tick. (NEXUS-1207)
- Give a subscriber that joins during a post the sticky event once. It could get it twice, or miss it on the first `TryPost`. This covers payloads, signals and mailboxes. (NEXUS-1207)
- Report a handler error together with a refused `Main` delivery. The refusal used to hide it. (NEXUS-1207)
- Keep delivering when a payload's destructor fails in a worker. The events behind it used to wait for the next worker, which might never come. The error goes to the async error hook. (NEXUS-1208)
- Send a coalesced event to the subscribers of its own post. A subscriber that joined during an open window missed the events of that window. (NEXUS-1208)
- Skip mailbox work of a released bus without touching its freed topics, and leave no mailbox item behind when a handler calls `Clear` during a post. (NEXUS-1208)
- Release a replaced sticky or coalesced event outside the topic locks. Its destructor could deadlock with another thread that used the topic. (NEXUS-1208)
- Report an inline `Background` error together with a refused `Main` delivery. The refusal used to hide it. (NEXUS-1208)
- Name the subscriber's place in the list of its own post when the scheduler rejects a callback. (NEXUS-1208)
- Deliver a burst of async posts from a few scheduled workers instead of scheduling every callback separately. A worker returns to the pool after 15 ms so other topics get a turn. (NEXUS-1206)
- Post to an idle typed or GUID topic with one atomic claim instead of the topic monitor and a copied subscriber list. Payload types that share a cache slot also use this path. (NEXUS-1206)
- Keep the counters of a topic at zero when one of its handlers calls `Clear`. The delivery or exception of that handler was counted afterwards. (NEXUS-1206)
- Add `bench/DispatchCost` to measure dispatch cost and async delivery at a fixed offered load. Synchronous posts measure about 3 to 7 times faster than iPub and NX Horizon. (NEXUS-1206)
- Start the private TTask pool with two workers. It can still grow to the same limit when independent jobs need more workers.
- Fix Win32 receiver and class lookups that put every address in one hash bucket.
- Release callbacks and payloads when a full or closed mailbox rejects work. Repeated drops previously leaked memory.
- Share a timer thread across the three built-in schedulers so positive delays leave workers available for other jobs.
- Use `AutoSubscribeWaitable` to stop and drain all attributed methods on one registration before freeing the receiver.
- Keep each benchmark event alive until `Post` returns. This fixes intermittent timeouts with multiple async EventHorizon subscribers. `SchedulerCompare` now exits with code 1 if any target fails.
- Verify the StrUtils SHA-256 and exact FixInsight counts separately while retaining the existing complexity limits for all other files.
- Use Foundation ordinal ignore-case matching for named topics, wildcard prefixes, attributed payloads, configuration and metrics. Locale-specific aliases may now be distinct.
- Report rejected sticky replays through topic exception counts and the async error hook while keeping subscriptions active.
- Run the full native Linux64 DUnitX suite from WSL with `build-and-run-tests-linux.sh`. Test runs now fail on empty or ignored selections. Windows and WSL API checks cover mailbox and lifetime operations across the test units.
- Release scheduler benchmark buses and join metric readers before freeing each run's state, including failure paths. (NEXUS-1196)
- Reduce first-post costs for many names by copying only the affected metrics bucket and its directory. (NEXUS-1191)
- Route named posts once and report the actual queue admission result. Avoid copying obviously different prefixes and allocating result arrays on wildcard misses. (NEXUS-1190)
- Pin benchmark peer sources in the setup guide and diagnose missing comparison units before compiling. (NEXUS-1189)
- Apply the current explicit named queue policy when the first payload subscription races configuration. (NEXUS-1195)
- Restore Linux64 compilation and validate weak receiver tracking against the platform VMT and page permissions. (NEXUS-1188)
- Release sticky payloads outside topic and registry locks on disable and Clear, preserving active configuration. (NEXUS-1185)
- Detach pending callbacks, subscriptions and mailbox work safely when an isolated bus is released. (NEXUS-1180)
- Recheck weak receiver identity for sticky replay and attributed named delivery, including reused object addresses. (NEXUS-1186)
- Remove a faulting scheduled wildcard from its own registry and preserve exact receivers. (NEXUS-1194)
- Trace actual handler invocation across posting, deferred and mailbox delivery and count deferred attributed failures. (NEXUS-1184)
- Retain scheduler and observer references throughout each invocation during concurrent replacement. (NEXUS-1187)
- Isolate failing diagnostics from event delivery, report observer failures and run metric callbacks outside queue monitors. (NEXUS-1183)
- Drain accepted posts after a handler failure and prevent pre-Clear drains taking new work. (NEXUS-1176)
- Route attributed payload handlers through topic admission, coalescing and aggregate error collection. (NEXUS-1178)
- Report actual mailbox acceptance and queue handoff for bounded payload topics. (NEXUS-1175)
- Honor positive coalescing windows on a fallback worker when delayed scheduling fails. (NEXUS-1182)
- Rearm coalescing after configuration changes. Pending keys from the previous configuration are discarded. (NEXUS-1177)
- Preserve long delayed posts and round positive scheduler delays up without integer overflow. (NEXUS-1181)
- Add an optional maxCron callback and a runnable interval and cron plan sample. (NEXUS-1193)
- Add ImaxSubscription.WaitAndUnsubscribe(timeoutMs) and suppress queued callbacks after unsubscribe. Rebuild consumers for the new interface ID. (NEXUS-1192)
- Cancel unstarted deferred deliveries on Clear and isolate the next batch from old completions. (NEXUS-1179)
- Isolate mailbox coalescing by subscription even when independent buses share a receiver. (NEXUS-1174)
- Keep GUID routing and statistics coherent during concurrent posts. (NEXUS-1173)
- Reuse the metric name when posting to an existing named typed topic.
- Tightened zero-window topic coalescing so it still flushes on a deferred scheduler turn instead of racing an inline flush, keeps one deferred turn even when delayed submission fails, and now has native DUnitX regressions for typed, named, and GUID zero-window plus delayed-submission fallback coverage.
- Polished the top-level docs again with a clearer "Start Here" / docs map flow, and added `MailboxWorkerIntegrationSample` as the realistic mailbox worker/control/progress sample. (T-1148)
- Polished the mailbox docs and maintained sample suite: added a mixed topic-family mailbox sample, extended the shutdown sample to cover `Close(False)`, refreshed the README mailbox landing sections, and added clearer sample guidance in the migration/sample docs. (T-1147)
- Added `MailboxOverflowSample` as the maintained bounded-mailbox overflow demo, showing `MailboxDropNewest` dropping later arrivals until the receiver pumps the mailbox. (T-1141)
- Added maintained mailbox benchmark modes plus CSV contract/docs for raw mailbox and mailbox-bound receiver handoff, and recorded that current evidence keeps the portable mailbox as the only shipped implementation because specialized mailbox thresholds were not met. (T-1142, T-1143)
- Published the full mailbox feature family and migration guidance in `README.md` / `MIGRATION.md`, covering typed, exact named, named-of, GUID, mailbox coalescing, mailbox overflow, and when to choose mailbox delivery over `Main`, `Async`, and `Background`. (T-1144, T-1042)
- Added mailbox-owned capacity and overflow policy on `TmaxMailbox` through `TmaxMailboxPolicy`, including `MailboxDropNewest`, `MailboxDropOldest`, `MailboxBlock`, and `MailboxDeadline`, while keeping the default mailbox path unbounded. Added regressions for direct mailbox posting, mailbox-bound bus delivery, coalescing replacement under bounded capacity, and the temporary-overflow contract. (T-1139, T-1140)
- Added `MailboxLatestWinsSample` as the maintained mailbox coalescing demo, showing same-key latest-pending replacement while unrelated keys keep their original queue slots under receiver-side mailbox pumping. (T-1137)
- Added mailbox-level coalescing for payload-carrying mailbox-bound subscriptions, using subscription-scoped latest-pending replacement while preserving FIFO order for unrelated keys and keeping in-flight work immutable. Added named-of and GUID parity plus shared-mailbox isolation regressions for the receiver-side coalescing layer. (T-1135, T-1136)
- Added GUID mailbox delivery through `SubscribeGuidOfIn<T>`, preserving interface-keyed GUID routing, sticky replay, and preset handling while expanding regression coverage for receiver affinity, sticky replay, FIFO ordering, unsubscribe or `Clear`, and `PostResultGuidOf<T>` mailbox handoff classification. (T-1132, T-1133)
- Added named typed mailbox delivery through `SubscribeNamedOfIn<T>`, preserving name-plus-type routing and preset inheritance while expanding regression coverage for receiver affinity, mixed-case routing, sticky replay, FIFO ordering, shared-name multi-type behavior, per-type preset fallback, and `PostResultNamedOf<T>` mailbox handoff classification. (T-1130, T-1131)
- Added exact named mailbox delivery through `SubscribeNamedIn`, updated the mailbox spec, and expanded regression coverage for receiver affinity, case-insensitive routing, sticky replay, FIFO ordering, unsubscribe or `Clear`, and `PostResultNamed` mailbox handoff classification. (T-1128, T-1129)
- Added portable mailbox delivery through `ImaxMailbox` / `TmaxMailbox`, typed `SubscribeIn<T>`, cooperative pumping docs, and mailbox lifecycle coverage for unsubscribe, `Clear`, close, timeout, and receiver affinity. (T-1121..T-1125)
- Removed the unused `lib/mORMot2` submodule, cleaned stale Delphi project search paths that still pointed at it, and updated the README to describe only the maintained foundation-unit build surface. (T-1119)
- Refreshed the README benchmark snapshot with current isolated Win32/Win64 async and posting framework medians, switched the published framework profile to `--max-inflight=0`, and documented RawThread as the dedicated-thread non-pool scheduler rather than a cross-framework throughput baseline. (T-1117)
- Default verification now includes a framework-only async benchmark smoke, and `SchedulerCompare` framework-only runs now exit cleanly under the published `--max-inflight=0` profile. (T-1118)
- Clarified the `Clear` runtime-reset contract across the spec, README, and design notes so explicit queue policies, queue presets, coalescing selectors/windows, scheduler identity, and bus main-thread identity survive `Clear` while queued runtime state is dropped. (T-1110)
- Clarified delayed-post failures as async-hook-only in the spec/README and added delayed no-hook regression coverage documenting that later failures are swallowed unless `maxSetAsyncErrorHandler` is installed. (T-1111)
- `EmaxDispatchError.Details` now reports explicit subscriber kind metadata (`Unknown`, `Exact`, `Wildcard`), and wildcard failures use zero-based wildcard indexes instead of negative sentinel values. (T-1112)
- `maxLogic.EventNexus.Threading.RawThread` now bypasses the Delphi thread pool and runs async/delayed work on dedicated `TThread` instances. (T-1116)
- Clarified dispatch tracing semantics: `TraceEnqueue` is a topic-queue event, while `TraceInvoke*` carries per-subscriber delivery mode. (T-1103)
- `bench/BenchHarness` now follows the supported Delphi bridge contract (`TmaxBus` / `maxBusObj(...)`) and ships with a maintained `bench/BenchHarness.dproj` build path. (T-1104)
- Added root stress entrypoints `run-stress.sh` / `run-stress.bat` and a dedicated `--stress-suite` mode in the test binary for on-demand async/delayed/coalesce stress runs. (T-1087)
- Default verification now builds `bench/SchedulerCompare`, runs a lightweight smoke profile, and validates the benchmark CSV contract automatically before completing the normal green gate. (T-1099)
- Shipped scheduler adapters (`MaxAsync`, `TTask`, `RawThread`) now share one positive-delay conversion rule: negative clamps to `0`, `0` stays immediate-eligible, and `1..999us` rounds up instead of collapsing inline on some backends. (T-1097)
- Documented intentional `SubscribeStrong*` APIs plus their caller-owned lifetime contract in the spec, README, design notes, and migration guide. (T-1094)
- Clarified delayed/coalescing timing as best-effort rather than exact microsecond wake-up precision, while explicitly requiring positive delays to remain delayed. (T-1095, T-1088)
- Expanded DUnitX coverage for delayed named-of/guid posting, GUID queue-preset precedence, and `PostResult` named-of/guid paths. (T-1081)
- Expanded `TTestPostResult` with GUID queue-pressure assertions for `PostResultGuidOf<T>` (`Queued` and `Dropped` outcomes). (T-1084)
- Added lightweight API coverage proxy reporting with numeric target enforcement (`build/report-api-test-coverage.*`, target file, and default test-flow gate). (T-1084)
- Deferred typed, named-of, and guid-of ordering now serializes same-topic deferred batches inside the bus, with deterministic reorder-scheduler coverage for direct `Post*` and `PostMany*` paths. (T-1091)
- Supported samples now use the Delphi bridge contract (`TmaxBus` / `maxBusObj(...)`) and the sample docs explicitly document Delphi-only generic API usage. (T-1093)
- `bench/SchedulerCompare` now emits cross-library comparison rows (`framework-compare`) for `EventNexus(TTask)`, `iPub`, and `EventHorizon` in the same CSV contract as scheduler rows. (T-1082)
- Benchmark threshold gates now validate only `scheduler-compare` rows, so cross-library rows can coexist without breaking scheduler regression checks. (T-1082)
- Scheduler benchmark project search paths now include `reference/` so iPub/EventHorizon comparison units build in CLI workflows. (T-1082)

### Fixed
- Prevent use-after-free in `BenchHarness` `mailbox-direct` mode when producers exit before the receiver drains, fix `RunStressSuite` teardown races, propagate build and analyzer failures in `run-stress.bat` and `build-static-analysis.bat`, and bind all subscription handles in `ConsoleSample`. (NEXUS-1212)
- Completed delayed posts now release their payloads even when the caller keeps the cancellation handle.
- Deferred auto-subscribed handlers on the same topic each receive their own callback and target.
- Long topic and mailbox deadlines no longer wrap into short waits or overflow during queued delivery.
- Typed mailbox subscriptions now honor sticky replay like the named and GUID mailbox paths, and the regression suite now pins mailbox close, delayed-overflow, closed-mailbox `PostResult`, and raw-thread zero-window clear boundaries.
- `Close(False)` now preserves already-queued mailbox work even when later closed-mailbox or delayed-overflow admissions fail, and the test suite now covers the close-boundary and delayed-overflow mailbox cases explicitly.
- `TryPost<T>`, `TryPostNamedOf<T>`, and `TryPostGuidOf<T>` no longer report success when mailbox-bound direct dispatch accepts no receiver, mailbox-bound temporary overflow no longer auto-unsubscribes live subscribers, and `PostResult<T>` now classifies accepted live mailbox handoff as `Queued`. (T-1139, T-1140)
- Deferred async batch handoff now uses an atomic continuation path, and the strong typed object-method overload family no longer applies weak-target AV/IP auto-prune heuristics in the generic deferred/sticky paths. Together these changes make the published `framework=strong` `10000`-event benchmark profile drain reliably again. (T-1146)
- `Clear` now preserves durable per-topic coalescing configuration and explicit queue policies while still dropping queued/runtime state at the clear boundary. (T-1100, T-1101)
- Named-of queue presets now resolve as explicit named policy, then name preset, then type preset, then `Unspecified`, and preset changes reapply that fallback to existing implicit named-of topics. (T-1108)
- `PostResult<T>`, `PostResultNamedOf<T>`, and `PostResultGuidOf<T>` no longer return `NoTopic` when live `AutoSubscribe` handlers are the effective receivers. (T-1102)
- `PostResult<T>`, `PostResultNamedOf<T>`, and `PostResultGuidOf<T>` now return `Queued` instead of `DispatchedInline` when deferred-only `AutoSubscribe` handlers are the effective receivers, using runtime-context-aware `Main`/`Background` classification. (T-1106)
- `DefaultAsync` fallback initialization is now synchronized, and the test suite includes a fresh-process race probe to prove concurrent first access still yields a single fallback scheduler instance. (T-1085)
- Delayed `Post*` execution now forwards post-time `EmaxDispatchError` / handler exceptions through the async error hook in both the normal delayed path and the delayed-submission fallback thread. (T-1096)
- `maxAsync` now preserves async/delayed semantics when enqueue or delayed submission fails by falling back to dedicated-thread execution before any final inline safety net, with deterministic scheduler fault-injection coverage. (T-1086)
- Inline `Main` dispatch on the main thread, console `DegradeToPosting`, and inline worker-thread `Background` now re-raise synchronous handler failures as `EmaxDispatchError` while still forwarding the async hook. (T-1089)
- `AutoSubscribe` now rejects attributed class methods, constructors, destructors, repeated attributes, and abstract methods instead of silently skipping invalid bindings. (T-1090)
- Delayed post fallback no longer executes immediately when delayed scheduler submission fails, and delayed handles now invalidate correctly across `Cancel` / `Clear` boundaries. (T-1092)

## [1.1.0] - 2026-02-26

### Added
- `tests/src/MaxEventNexus.Testing.pas` with a DUnitX-backed `TmaxTestCase` compatibility layer and RTTI published-method suite runner. (T-1044, T-1045)
- Added posting outcome APIs `PostResult<T>`, `PostResultNamed`, `PostResultNamedOf<T>`, and `PostResultGuidOf<T>` returning `TmaxPostResult`. (T-1063)
- Added dispatch tracing surface `maxSetDispatchTrace` with `TmaxDispatchTrace` events (`TraceEnqueue`, `TraceInvokeStart`, `TraceInvokeEnd`, `TraceInvokeError`). (T-1064)
- Added bulk dispatch helpers `PostMany<T>`, `PostManyNamedOf<T>`, and `PostManyGuidOf<T>`. (T-1065)
- Added named wildcard subscriptions via `SubscribeNamedWildcard` with deterministic precedence (`exact`, then longer-prefix wildcard, then token order). (T-1066)
- Added structured aggregate error metadata via `EmaxDispatchError.Details` / `TmaxDispatchErrorDetail`. (T-1067)
- Added delayed posting APIs (`PostDelayed<T>`, `PostDelayedNamed`, `PostDelayedNamedOf<T>`, `PostDelayedGuidOf<T>`) with cancellable handle `ImaxDelayedPost`. (T-1076)
- Added regression suites `TTestPostResult`, `TTestTracingHooks`, `TTestBulkDispatch`, `TTestWildcardNamed`, and `TTestDispatchErrorDetails`. (T-1063..T-1067)
- Added delayed-posting hardening coverage for zero-delay metrics/cancel semantics and deterministic long-delay pending/cancel lifecycle assertions. (T-1077)

### Changed
- Runtime units are now Delphi-only (FPC conditionals removed from `maxLogic.EventNexus*` public/runtime paths) and the full group project builds in Debug with updated samples/bench wiring. (T-1043)
- Test runner switched from `TSynTests` to DUnitX (`tests/MaxEventNexusTests.dpr`), with existing behavioral coverage executed through the DUnitX fixture. (T-1044, T-1045)
- Legacy suite runner now includes all previously omitted fixtures (`TTestAutoSubscribe`, `TTestMetricsConcurrent`, `TTestInterfaceGenerics`), expanding regular unit-test coverage. (T-1069)
- Test build scripts now target Delphi Debug explicitly (`build-tests.sh` / `build-tests.bat`) to match the DUnitX harness path used by CI/local runs. (T-1046)
- Rewrote README, design, migration, and spec docs for Delphi-only support and DUnitX workflows; removed stale cross-compiler guidance from active docs. (T-1047, T-1025)
- Documented queue preset category defaults/override behavior plus high-water metric signaling in the public docs/spec. (T-1027)
- Documented that `Post` no longer uses a global bus lock and clarified per-topic synchronization strategy. (T-1039)
- Named-topic keys now use comparer-driven case-insensitive lookups (no uppercase normalization helper in hot paths). (T-1049)
- Core topic counters now use native `TInterlocked` operations directly, and core string handling uses Delphi-native `string` aliasing. (T-1050)
- Typed/named topic snapshots now use versioned cache reuse to avoid repeated subscriber-array copies when no structural mutations occur. (T-1008)
- Added diagnostics-policy enforcement in `build-delphi.bat` with regex allowlist (`build/diagnostics-policy.regex`); test scripts now fail on untriaged warnings/hints. (T-1052)
- Added `build-static-analysis.sh` / `build-static-analysis.bat` wrappers to run Delphi static-analysis baselines via DelphiAIKit/FixInsight and normalize outputs under `build/analysis/` (with explicit tool-unavailable markers when needed). (T-1055)
- Reduced FixInsight top-code debt in the core test suite by refactoring long/variable-heavy coverage paths (`C101/C103` baseline `24/20` to `21/17`) without public API changes. (T-1072)
- Continued FixInsight debt reduction in high-density test fixtures and tightened tracked thresholds to `C101=20`, `C103=14`. (T-1075)
- Reduced test-local `O804` static-analysis debt in high-density fixtures; remaining `C102/O804` findings are now isolated to shared foundation `maxlogic.strutils`. (T-1078)
- Reduced shared foundation `C102/O804` static-analysis debt in `maxlogic.strutils` using compatibility-safe suppressions and cleanup, without public API signature changes. (T-1079)
- Cleared additional non-noise FixInsight warnings across tests/foundation units (`W519`, `W528`, `W505`), while keeping API compatibility and analyzer thresholds green. (T-1080)
- Cleared remaining actionable FixInsight warnings (`C110`, `W515`, `W524`) in `maxAsync` with compatibility-safe fixes/suppressions and no behavior regressions. (T-1083)
- Added analyzer-threshold gate scripts (`build/check-analysis-thresholds.sh` + `.bat`) with tracked FixInsight limits (`build/analysis/analysis-thresholds.csv`) to fail on `C101`/`C103` regressions. (T-1073)
- Default test-run entrypoints now include analyzer gating (`build-and-run-tests.bat` runs static analysis + `check-analysis-thresholds` after DUnitX execution). (T-1074)
- Added ADR-0004 with Delphi 12 API-polish accept/reject decisions and explicit public-signature impact guardrails for Phase 2 work. (T-1056)
- Added benchmark threshold gates (`build/check-benchmark-thresholds.sh` + `.bat`) with scheduler profile limits from `bench/scheduler-thresholds.csv` to fail CI/local runs on latency/throughput regressions. (T-1057)
- Updated README and benchmark docs to remove the dead `CompareBuses.dproj` build guidance and document the supported `SchedulerCompare` smoke path. (T-1098)
- Replaced legacy `maxAsBus(...)` shim with typed bridge overloads `maxBusObj` / `maxBusObj(aIntf)` and migrated runtime docs/tests/samples accordingly. (T-1048)
- Scheduler benchmark now has a documented output contract (clock source + nearest-rank percentiles + CSV schema/status columns) and supports contention-focused metrics-reader load profiles. (T-1019)
- Async benchmark harness now applies bounded queue/in-flight guards, uses `TTask.Future` metrics readers, and caps `maxAsync` to one in-process async run to avoid cumulative memory-pressure failures during scheduler comparisons. (T-1053, T-1054)
- Topic metric counters now use padded counter slots to reduce cross-counter cache-line contention under concurrent posting. (T-1007)
- Extension backlog governance moved to explicit ADR control: initial freeze via ADR-0003, partial unfreeze for delivered items (`T-1063..T-1067`), and roadmap drop for remaining legacy extension tasks (`T-1010`, `T-1014`, `T-1015`). (T-1010..T-1015, T-1063..T-1067)
- Config/metrics lock primitives are now Delphi 12 `TLightweightMREW`-based instead of monitor objects, preserving existing mutation semantics while modernizing lock infrastructure. (T-1051)
- Clarified spec behavior for coalesced delivery exception surfacing and scoped high-water warning thresholds to unbounded queues (`MaxDepth = 0`). (T-1058..T-1062)
- Refined spec contracts for `TryPost*`, `Clear`, AutoSubscribe, and coalescing edge behavior; extension backlog items 1-5 were unfrozen and reactivated (`T-1063..T-1067`). (T-1063..T-1068)

### Fixed
- Sample and benchmark programs now call generic bus APIs through `maxBusObj(...)` typed bridge helpers so they compile against the current Delphi interface surface. (T-1043, T-1048)
- `TmaxMaxAsyncScheduler` and `TmaxTTaskScheduler` now degrade to inline execution if async task submission fails, preventing benchmark-profile dispatch failures from transient thread/scheduler allocation errors. (T-1053, T-1054)
- Topic queue processing now resets `fProcessing` and wakes waiters when synchronous handler dispatch raises, preventing stalled queues after aggregate failures. (T-1058)
- Metrics-index snapshots are now read under the metrics read lock in `GetTotals`/`GetStats*`, removing concurrent read/write races. (T-1059)
- Sticky first-call `TryPost*` paths now increment `PostsTotal` (`TryPost<T>`, named, named-of, guid-of), matching metrics semantics in all posting paths. (T-1060)
- `Clear` no longer rebinds bus main-thread identity; strict main-thread policy behavior now remains stable across clear cycles. (T-1061)
- AutoSubscribe named zero-argument handlers now bind per-method pointers safely instead of capturing loop-local RTTI method state. (T-1062)
- Delphi AutoSubscribe one-parameter handlers now bind for typed/named/guid attributed methods without generic-method RTTI lookup, removing `SubscribeNamedOf` binding failures. (T-1070)
- Pre-`Clear` subscription handles are now inert: `Clear` deactivates subscription states and avoids token reuse collisions across clear cycles. (T-1068)

## [1.0.0] - 2025-12-15

### Added
- DESIGN.md detailing topics, queues, sticky cache, coalescer, and metrics architecture. (spec.md#1.1-goals)
- Unit test for subscription churn and per-topic ordering. (spec.md#15-testing-matrix)
- Unit test verifying sticky events deliver last value to late subscribers. (spec.md#8-sticky)
- Unit test validating coalesced events deliver latest value per key. (spec.md#8-coalescing)
- Unit test ensuring zero-window coalescing batches sequential posts and delivers only the last value. (spec.md#8-coalescing)
- Unit test confirming queue overflow policies drop or block according to configured behavior. (spec.md#8.7-back-pressure--bounded-queues)
- Metrics counters now track posts, deliveries, drops, and exceptions with tests covering each. (spec.md#11-error-semantics)
- Fuzz test spawns concurrent posters with randomized delivery modes to detect race conditions. (spec.md#15-testing-matrix)
- Unit test confirms Async and Background deliveries execute off the posting thread. (spec.md#4.2-delivery-modes)
- Unit test ensures UnsubscribeAllFor removes all handlers for a target and prevents further dispatch. (spec.md#15-testing-matrix)
- Unit test verifies nested procedure subscriptions are removed via UnsubscribeAllFor on FPC. (spec.md#3-platform--compiler-support)
- Benchmark harness with configurable producers, consumers, payload sizes, and optional sticky/coalesce toggles. (spec.md#16-final-review--proposed-extensions)
- Console sample demonstrating typed, named, and GUID topics with delivery modes, sticky events, coalescing, and queue policy. (spec.md#1.1-goals)
- Unit tests covering named and GUID topics including sticky, coalescing, queue policies, and metrics to raise coverage beyond 85%. (spec.md#15-testing-matrix)
- UI sample demonstrating Main delivery with throttled updates and FPC console counterpart. (spec.md#1.1-goals)
- `fpc.cfg` includes lib/maxEventNexus in search paths for sample builds. (spec.md#3-platform--compiler-support)
- KPI thresholds documented for benchmark harness. (spec.md#16-final-review--proposed-extensions)
- `MaxLogic.fpc.compatibility` unit and `delphimode.inc` copied from GlobalLib for cross-compiler anonymous method support. (spec.md#3-platform--compiler-support)
- Configurable Main-thread degradation policy via `TmaxMainThreadPolicy` + `maxSetMainThreadPolicy`. (T-1003)
- GUID-topic advanced controls: `TryPostGuidOf`, GUID coalescing, GUID queue policies, and GUID stats retrieval. (T-1035)
- Metric sampling throttling via `maxSetMetricSampleInterval` to limit callback frequency on high-rate topics. (T-1004)
- Queue policy presets (`TmaxQueuePreset` + `maxSetQueuePreset*`) to apply spec defaults unless an explicit policy is set. (T-1029)
- Defined `max_BUS_VERSION` constant and VERSION file to start SemVer at v0.1.0. (spec.md#1.1-goals)

### Changed
- Renamed the aggregate dispatch exception type from EmaxAggregateException to EmaxDispatchError. (T-1033)
- Removed the global bus lock in favor of finer-grained synchronization for topic dictionaries and per-topic state. (T-1040)
- Removed DEBUG logging plumbing from the core bus unit. (T-1009)
- `maxSetAsyncScheduler` now updates the live singleton bus so runtime scheduler swaps take effect immediately. (T-1030)
- Posting-mode Post/TryPost dispatch avoids per-subscriber heap allocations on the hot path. (T-1031)
- Metrics reads (`GetTotals`/`GetStats*`) no longer take bus locks; per-topic stats snapshots are served from atomic counters. (T-1036)

### Fixed
- Defined `TmaxProc` as plain procedure on FPC to align cross-compiler handler types. (spec.md#3-platform--compiler-support)
- Replaced TMethod-based target lookup with explicit subscriber target field for FPC compatibility. (spec.md#3-platform--compiler-support)
- Corrected `SyncObjs` unit casing to `syncobjs` for FPC Linux builds. (spec.md#3-platform--compiler-support)
- Removed obsolete `specialize` keywords so generics compile under FPC 3.2.2 Delphi mode. (spec.md#3-platform--compiler-support)
- Replaced anonymous-thread async adapter with compatibility-backed worker scheduling so FPC builds without Delphi-only `CreateAnonymousThread` usage. (spec.md#3-platform--compiler-support)
- Zero-window coalescing now defers dispatch until after the posting cycle, allowing intermediate posts to merge. (spec.md#8-coalescing)
- Fixed Delphi weak-target liveness for object-method subscribers. (T-1022)
- Fixed coalescing flush scheduling and exception-path invoke-box ownership. (T-1041)
- High-water reset now emits a metric sample on reset so warnings can re-trigger later. (T-1005)
- Forward-declared typed topics and qualified default delivery enums to progress FPC 3.2.2 builds. (spec.md#3-platform--compiler-support)
- Replaced `TMonitor` with cross-compiler synchronization primitives, enabling FPC builds without Delphi RTL dependencies. (spec.md#3-platform--compiler-support)
- Console sample includes delphimode include and prefixed locals for FPC builds. (spec.md#3-platform--compiler-support)
- UI sample now unsubscribes handler and prevents multiple producer threads. (spec.md#1.1-goals)
- Removed invalid RTLEventWaitFor assignment so FPC builds succeed. (spec.md#3-platform--compiler-support)
- FPC monitor Wait(aTimeout) now reports timeout using TEvent so False returns on elapsed waits. (spec.md#3-platform--compiler-support)
- Generic bus methods restored for FPC 3.2.2 via compatibility unit. (spec.md#3-platform--compiler-support)


## [0.1.0] - 2025-09-11

### Added
- Repository skeleton with src/, tests/, samples/, bench, docs, and .ci directories.
- Core type definitions and interfaces for the bus (`TmaxProc`, `ImaxBus`, and related).
- Default async adapter wrapping maxAsync for thread marshaling.
- Topic registry with copy-on-write subscriber storage and weak target handling.
- Public API for subscribe/post/unsubscribe with `TryPost*` variants.
- Delivery modes (Posting, Main, Async, Background) preserving per-topic ordering.
- Sticky cache allowing late subscribers to receive the last event.
- Coalescing mechanism with per-topic pending dictionary and key selectors.
- Async error hook for forwarding handler exceptions.
- MaxLogic proprietary LICENSE and NOTICE files.
- Integrated coalescing with queue back-pressure policies honoring overflow rules. (spec.md#8-coalescing)
- Established changelog and contributing guide documenting SemVer and Conventional Commit rules. (spec.md#1.1-goals)
- GitHub issue templates and pull request template to align contributions with spec sections. (spec.md#1.1-goals)
- Documented branching strategy with `dev` and `main` branches and SemVer `vX.Y.Z` tags. (spec.md#1.1-goals)
- Definition of Done outlining test, lint, documentation, and sample criteria. (spec.md#1.1-goals)
- README with quick-start usage example and links to bus specification. (spec.md#1.1-goals)
- Delphi-only `maxSubscribeAttribute` with `AutoSubscribe`/`AutoUnsubscribe` helpers and example sample. (spec.md#5.3-attribute-delphi-only)
- Manual subscription sample demonstrating parity with attribute-based registration. (spec.md#3.2-language-features)
- Migration guide mapping iPub and NX Horizon concepts to EventNexus APIs. (spec.md#13-interop--migration)

### Changed
- Added `RunDelayed` to async adapter and replaced blocking sleeps in coalescing with scheduler-based dispatch, unifying implementation across posting functions. (spec.md#8-coalescing)
- Clarified `aWindowUs` edge-case behavior for negative or sub-millisecond windows. (spec.md#8-coalescing)
- Aggregated synchronous handler exceptions via `EmaxAggregateException`, ensuring all Posting-mode errors surface after dispatch. (spec.md#11-error-semantics)
- Count handler exceptions in metrics totals. (spec.md#11-error-semantics)
- Wrapped Delphi-only procedure types and tests with max_DELPHI conditionals to prep FPC builds. (spec.md#3-platform--compiler-support)
