# ADR-0001: Queue policy presets

- Status: Accepted
- Date: 2026-02-23
- Deciders: EventNexus maintainers

## Context

A progress update can replace an older update. Dropping a command to make room for a newer command can change what the program does. We need different defaults for these cases, with a way to override them on a single topic.

## Decision

Use `TmaxBus.PolicyForPreset` to supply these defaults for `TmaxQueuePolicy`.

| Preset | MaxDepth | Overflow | DeadlineUs |
| --- | ---: | --- | ---: |
| `State` | 256 | `DropOldest` | 0 |
| `Action` | 1024 | `Deadline` | 2000 |
| `ControlPlane` | 1 | `Block` | 0 |
| `Unspecified` | 0 | `DropNewest` | 0 |

`MaxDepth` counts items waiting for dispatch. A depth limit of zero leaves the queue unbounded, so `Unspecified` never drops a post for lack of space.

Use `maxSetQueuePresetForType`, `maxSetQueuePresetNamed` and `maxSetQueuePresetGuid` for the shared bus. A preset change applies to existing topics that still inherit their settings. An explicit `SetPolicy*` takes precedence.

For `PostNamedOf<T>`, the bus checks the explicit name policy first, then the name preset, then the type preset for `T`. If none applies, it uses `Unspecified`.

## Consequences

A blocking policy can stall the publisher. Use `ControlPlane` only when the thread draining the queue can make progress while the publisher waits. A receiver's [mailbox capacity](../../README.md#mailbox-delivery) is independent of the topic limit.

For unbounded topics, the bus tracks when queue depth rises above 10,000 and when it falls back to 5,000 or below. Each transition resets the sampling timer so a metrics callback can observe the change without waiting for the usual interval.
