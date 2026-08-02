# ADR 028: Expose dispatch history through reader commands

## Status

Accepted — 2026-08-01

## Purpose

Give a person two read-only command-line views of what is running and what happened, without adding a public event-stream contract that would freeze cowork's storage format.

## Context

The orchestrator's ten tools answer questions about one dispatch at a time. A person at a terminal has different questions: what is running right now across every host, and what happened in order after the fact. Answering those by calling `status` in a loop is worse than having a view built for it.

The temptation is to expose the event file and let people tail it. That would turn an internal storage detail into a contract nobody could change afterwards. The distinction this record draws is between a *reader*, which is a program cowork ships and may reimplement freely, and a *stream*, which is a format other programs would depend on.

Two failures found in the shipping build set the honesty bar. An unreadable event stream was presented as an empty one, so a machine that could not be read looked like a machine with nothing on it. And a dispatch whose terminal line was torn kept rendering as live indefinitely, because the gap was reported once and then forgotten.

## Decision

1. **Cowork ships two read-only reader commands.** `cowork watch` shows what is running now and what each dispatch has been doing. `cowork timeline` shows what happened, in order, after the fact. The split is deliberate: they answer different questions and default differently.

2. **Readers are strictly read-only, and they read through the station.** They start no dispatch, mutate no record and take no ownership. They do not open the store directly: they ask the station, which is the only process holding the lifecycle log and the authoritative records. A reader whose station is not running reports that, rather than reading around it.

3. **Readers are not the MCP surface.** The ten core tools of [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) are unchanged and gain no members. These commands are for a person at a terminal, not for an orchestrating agent, which already has `status`, `output`, and `list`.

4. **No public event-tail contract exists.** The on-disk representation is private, as [ADR 030](030-maintain-a-private-station-written-lifecycle-log.md) requires. These commands are the supported way to read history; the files beneath them may change shape in any release without a superseding record.

5. **`watch` defaults to the caller's own work; `timeline` defaults to everything.** The common question about what is running is about your own dispatches, and the common question about what happened is not. An explicit scope overrides either default.

6. **An unreadable source is never rendered as an empty one.** A store, record, or event file that cannot be read produces a named read failure in the output. A reader distinguishes "cowork looked and there is nothing" from "cowork could not look", exactly as containment distinguishes `clean` from `unchecked`.

7. **A reported gap stays visible for the rest of the view.** Where a dispatch's ending could not be parsed, every later frame continues to carry the gap rather than reverting to a confident state. A dispatch with an unreadable ending is never rendered as live.

8. **Readers apply the same redaction as durable retention.** Known credential bytes are redacted before display under [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) and [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md). A reader is an output boundary like any other.

9. **A reader shows historical events as events and current lifecycle as the authoritative record, and infers neither from the other.** It does not derive a state from silence, grade a worker, or rank backends. Where a record is ambiguous, the ambiguity is displayed.

10. **Reader output is for people and is not a machine contract.** Its layout may change between releases. A caller that needs stable structured data uses the MCP tools, which have versioned schemas.

## Consequences

- A person can answer "what is running" and "what happened" without a loop of tool calls.
- Cowork keeps the freedom to change its storage, because nothing outside it reads the files.
- Two commands exist outside the MCP surface and need their own coverage.
- A machine whose store is unreadable produces a visibly broken view rather than a reassuringly empty one, which is the intended trade.
- Anyone wanting a stable machine-readable history is deliberately not served here.

## Confirmation

The decision is confirmed when `watch` defaults to the caller's own dispatches and `timeline` to all of them; a store made unreadable produces a named read failure rather than an empty board; a dispatch with a deliberately torn terminal line is never rendered live and carries its gap in every later frame; a known credential planted in retained output is redacted in both views; and neither command mutates any record or acquires a lease while running against a live store.

## Provenance

Re-cut from the reader design in original ADR 001 and the event-ownership rules in original ADR 003, together with the unreadable-stream and torn-ending findings verified against the shipping build. The recut package removed the subject as a public event contract; it is restored here as a reader, which is what actually ships, with the stream contract still refused.
