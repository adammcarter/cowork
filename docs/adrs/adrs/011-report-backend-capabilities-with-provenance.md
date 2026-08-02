# ADR 011: Report backend capabilities with provenance

## Status

Accepted — 2026-08-01

## Purpose

Let callers enumerate visible backends and their current capabilities without cowork ranking them or presenting configuration assertions as observed facts.

## Context

The orchestrator must choose a worker before dispatch. Guessing from a backend name is unreliable: two CLI rows may wrap the same binary differently, an endpoint may be unreachable, a live session may be configured but not working, and workspace authority differs by transport.

A capability interface is useful only if it says both what is supported and how cowork knows.

## Decision

1. **`capabilities` enumerates every visible configured CLI and every visible discovered endpoint model.** When a configured provider cannot enumerate models, the response includes one provider-level diagnostic row rather than inventing a model backend or making the provider disappear. It returns unavailable and unknown rows as well as available ones.

2. **Each capability row has a stable backend identifier and origin.** It includes the transport, selected protocol or dialect, global configuration origin, configuration snapshot digest, and—where applicable—the provider and model from which the backend was derived.

3. **Availability is a live observation with a timestamp.** For a CLI, cowork checks the resolved executable and may perform only a bounded, reviewed, non-task protocol handshake; configuration cannot supply an arbitrary probe command. For an endpoint, it performs model discovery or the dialect's availability probe. Results include `observed_at`, the probe type, and a diagnostic when unavailable or unknown.

4. **Operational capabilities are explicit and tri-state.** At minimum v1 reports:

   - one-shot dispatch support;
   - live messaging support;
   - follow-up support;
   - workspace support and its semantics;
   - observable activity suitable for an idle limit;
   - endpoint tool support;
   - configured verdict evidence strength; and
   - secure or insecure endpoint transport.

   A value is `supported`, `unsupported`, or `configured_unverified` where configuration can assert a mechanism cowork has not yet observed.

5. **Capability source is carried per fact.** Facts identify whether they are `observed`, `protocol_derived`, or `configured`. A Boolean without provenance is not sufficient for a claim that may be asserted by a descriptor.

6. **The interface reports conditional workspace differences rather than flattening them.** A CLI row states that a non-null workspace is `cwd_only` and `null` is `unconfined_same_uid`. An endpoint row states that a non-null workspace enables `tool_confined` file tools and `null` means `no_local_filesystem`. Capability rows describe those choices; only a dispatch record contains the selected path.

7. **Capabilities do not include quality, preference, cost, speed ranking, trustworthiness, or recommended use.** Cowork may report measured availability and protocol features but never tells the caller which backend is “best”.

8. **A capability result is advisory, not a reservation.** Availability may change immediately after the call. `dispatch` revalidates its preconditions and reports the observed failure; it never falls back to another visible backend.

9. **No stale value is presented as current.** V1 performs the probe for the call. A future cache must expose both observation time and staleness and requires a superseding ADR before it can answer a request for live availability.

10. **Profile filtering is applied before enumeration.** A backend masked by the selected profiles is not dispatchable and does not appear as an alternative in that project, even if globally configured.

## Consequences

- The orchestrator can choose a worker from facts rather than names or assumptions.
- Capability calls may incur filesystem checks, process handshakes, or network latency.
- Configured support is still useful but visibly weaker than observed support.
- Callers must handle unavailable, unknown, and differing workspace semantics.
- Cowork remains neutral because it reports facts and does not rank them.

## Confirmation

The decision is satisfied when two differently configured rows for the same executable can report different capabilities, an unreachable endpoint remains visible with its diagnostic, a configured-but-unproven session is not labelled observed, and dispatch rechecks a backend that became unavailable after enumeration.

## Provenance

Re-cut from the capability rules in original ADRs 000 and 001, live provider probing in original ADR 005, protocol-derived capability decisions in original ADRs 006 and 007, and evidence-provenance distinctions from original ADRs 007 and 009.
