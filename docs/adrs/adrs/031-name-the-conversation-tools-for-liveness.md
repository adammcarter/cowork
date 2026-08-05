# ADR 031: Name the conversation tools for liveness

## Status

Accepted — 2026-08-05

Supersedes the tool names `send` and `follow_up` in [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 2, under that ADR's own clause 11. Every other part of ADR 016 stands.

## Purpose

Rename `send` to `reply` and `follow_up` to `resume`, so the two tools say which one leaves the worker alive.

## Context

Two tools continue a piece of work, and they are not interchangeable. One writes to a worker that is still running and waiting. The other starts a fresh worker that reloads a finished one's context from a continuation handle. The difference is liveness — the same distinction [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) calls load-bearing when it separates `awaiting_input`, a worker still running, from `needs_input`, a worker that has gone.

`send` and `follow_up` carry none of that. `send` says a direction and not a recipient; anything can be sent anywhere. `follow_up` says a sequence and not a mechanism; replying to a live worker is also following up, in ordinary English. A caller reading the tool list cannot tell which one keeps the process, and the answer is not inferable from the names — it has to be looked up, every time, by everyone.

That cost is paid on the surface [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) exists to keep clear, by callers who are frequently language models choosing a tool from its name and one line of description. A name that must be disambiguated by documentation is a name that will sometimes be chosen wrongly.

The names are also being fixed at the cheapest moment there will ever be. Neither tool is built: `send` has no live state to send to, and `follow_up` has no continuation-handle machinery. Nothing external consumes either. The rename costs a schema regeneration now and grows more expensive every day after.

## Decision

1. **`send` becomes `reply`.** `reply(id, message)` writes one message to a live interactive dispatch that is waiting for input. You reply to something that is waiting for you.

2. **`follow_up` becomes `resume`.** `resume(...)` starts a new dispatch that continues a terminal predecessor's context through a continuation handle. You resume something that stopped.

3. **The count and the boundaries are unchanged.** There are still ten core tools. This ADR renames two of them and alters no argument, no return, no refusal, and no semantic boundary. [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 4's refusal rules apply verbatim to the new names: `reply` requires a live interactive state; `resume` requires a terminal predecessor other than `blocked`, a valid continuation handle, a visible backend, and a matching compatibility fingerprint.

4. **The old names are removed, not aliased.** A surface that serves both spellings teaches callers that either is correct and doubles every future contract question. A caller naming `send` or `follow_up` is refused by name as an unknown tool, exactly as any other unknown name is.

5. **The protocol version increments**, as [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 11 requires of a breaking core tool name change. The generated schema reference is regenerated from the implementation; this ADR owns the names and never the field-level syntax.

6. **Prose in accepted ADRs is not rewritten.** Earlier decisions that name `send` or `follow_up` continue to mean the tools now called `reply` and `resume`. Editing accepted records to match a later decision would destroy the provenance those records exist to keep; this ADR is the mapping.

7. **The rename carries no behaviour.** It does not change which states are live, what a turn is, how a continuation handle is validated, or what either tool refuses. Any behavioural change to the conversation belongs to the decision that introduces it, not to this one.

## Consequences

- A caller can tell from the tool list which operation keeps the worker alive.
- The two tools stop being confusable in exactly the situation where confusing them is expensive: a live worker addressed with `resume` would start a second process, and a dead one addressed with `reply` would be refused after the caller had already assumed continuity.
- The protocol version moves, so a client pinned to the old version is refused rather than silently served a surface it does not know.
- Accepted ADRs now use two vocabularies, and this ADR is the only bridge between them.
- The rename is free today and would not have been in a month.

## Confirmation

The decision is confirmed when the served tool list contains `reply` and `resume` and neither `send` nor `follow_up`; a call to either old name is refused as an unknown tool rather than accepted; the protocol version reported by the server has incremented; the generated schema reference names the new tools with unchanged arguments and returns; and [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 4's refusals hold under the new names with no rule added or dropped.

## Provenance

Raised by the owner while framing the live-session slice, after `send` and `follow_up` could not be told apart without explanation. The naming argument is the one [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) already makes about `awaiting_input` versus `needs_input`, applied to the tools that act on those states rather than to the states themselves.
