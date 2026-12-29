# ADR-0004: Delphi 12 API compatibility

- Status: Accepted
- Date: 2026-02-24
- Deciders: EventNexus maintainers

## Context

We reviewed the public bus interfaces, `TmaxBus` and the global helpers to decide which changes could ship without requiring callers to rewrite their code. This decision covers the second phase of the Delphi 12 work.

## Decision

Keep the interface and class split from [ADR-0002](ADR-0002-delphi-interface-bridge.md). Use `maxBusObj` to reach generic methods, and check casts inside the implementation. Use explicit integer widths when combining metric counters across Win32 and Win64. Let closures own scheduled work so callbacks don't have to free themselves during shutdown.

We rejected three proposals for this phase.

- Renaming public identifiers for consistency would add migration work for consumers.
- Combining the four bus interfaces would change the contract for callers and implementers.
- Moving generic methods to interfaces would fail to compile in Delphi 12 with `E2535`.

We deferred removing `maxBus` and `maxBusObj`. Requiring every caller to construct or inject a bus would need a separate migration decision.

## Consequences

These changes can be made behind the existing public signatures. A subsequent proposal to change a signature needs its own decision and migration notes. See the [migration guide](../../MIGRATION.md) for changes since this decision.
