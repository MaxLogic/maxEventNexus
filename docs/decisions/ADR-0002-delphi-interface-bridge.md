# ADR-0002: Generic methods on the bus

- Status: Accepted
- Date: 2026-02-23
- Deciders: EventNexus maintainers

## Context

A caller holding an `ImaxBus` needs to post typed values. Declaring `Post<T>` on a Delphi 12 interface fails with compiler error `E2535`. The restriction applies to methods with their own type parameters.

## Decision

Keep `ImaxBus`, `ImaxBusAdvanced`, `ImaxBusQueues` and `ImaxBusMetrics` non-generic. Declare generic methods on `TmaxBus`. Replace the old `maxAsBus` helper with two overloads.

- `maxBusObj: TmaxBus` returns the shared bus.
- `maxBusObj(const aIntf: IInterface): TmaxBus` returns the bus behind the supplied interface.

## Consequences

A caller can post a named signal with `lBus.PostNamed('refresh')` and a typed value with `maxBusObj(lBus).Post<Integer>(42)`. Both calls reach the same bus. Omitting `lBus` from the second call would send the integer to the shared bus, which matters when a test or service owns an isolated instance.

The returned object is borrowed. Keep the [owning interface](../../README.md#shared-and-isolated-buses) alive and don't call `Free` on the result.
