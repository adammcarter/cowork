# ADR 009: Relay endpoint protocols faithfully

## Status

Accepted — 2026-08-01

## Purpose

Drive each HTTP worker as a faithful client of its selected dialect without flattening protocol continuations, declarations, errors, or metadata into plain text.

## Context

Endpoint models can return structured reasoning, tool calls, provider errors, usage, continuation handles, and finish reasons. Treating every HTTP 200 response as a completed text answer discards evidence and misclassifies a request for tools as success.

Cowork must speak enough of the endpoint's native contract to dispatch and manage work, but it must not become a model-context optimiser or reinterpret the provider's cognition.

## Decision

1. **A reviewed endpoint dialect owns one coherent wire.** It defines model discovery, request and response shapes, resource paths, authentication placement, streaming frames, message roles, tool-call encoding, tool-result encoding, finish reasons, continuation handles, and structured errors.

2. **Cowork owns only the conversation required to relay the live dispatch.** It appends the task, model messages, validated tool calls, tool results, and later caller messages in the order the dialect requires. It does not compact, summarise, repair, reorder, or optimise the conversation.

3. **A tool-call finish is a continuation, not a terminal outcome.** Cowork validates and executes the call under [ADR 010](010-limit-endpoint-workers-to-a-snapshotted-tool-authority.md), appends the result, and continues the same bounded turn. Only a protocol-defined terminal declaration or an execution bound ends the dispatch.

4. **Protocol declarations outrank generic HTTP success.** A truncation or error finish reason inside HTTP 200 is retained and mapped under [ADR 001](001-define-coworks-evidence-and-truth-model.md). Cowork does not call the dispatch successful merely because the transport request succeeded.

5. **Provider-native evidence is preserved, not interpreted.** Reasoning fields, tool-call identifiers, finish details, usage metadata, structured provider codes, and response messages are retained under [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md) after required redaction. Cowork does not use reasoning prose to infer quality, progress, blockage, or a new lifecycle state.

6. **Malformed protocol material is not silently repaired.** Invalid JSON, duplicate identifiers, missing required fields, unknown finish reasons, and responses that violate the selected dialect produce a protocol diagnostic. Cowork preserves the safe raw evidence it observed and never switches dialects mid-dispatch.

7. **Streaming and non-streaming remain distinct.** A streaming dialect exposes qualifying worker-origin frames as observable activity. Transport keepalives, headers, empty frames, and cowork-generated acknowledgements do not count as worker activity. A non-streaming request is bounded by request and total deadlines rather than a fabricated progress signal.

8. **Interactive endpoint messaging reuses the live conversation.** After a successful interactive turn, the dispatch may enter `awaiting_input`; `send` appends one caller message and starts another bounded request, while `finish` closes the live conversation. This state belongs to the same dispatch and is not cross-dispatch continuation.

9. **Follow-up uses only a real protocol continuation handle.** A terminal response may yield an opaque handle stored as private dispatch state. A new `follow_up` dispatch may consume it only when [ADR 003](003-model-workers-by-transport-and-protocol.md)'s compatibility fingerprint matches. Cowork never simulates continuity by copying old output into a new unrelated task.

10. **The protocol and credential authority are fixed for the dispatch.** Redirects that change host, port, scheme, or credential authority are refused unless the reviewed dialect defines a safe same-authority redirect. Cowork never sends a credential to an origin not present in the accepted snapshot.

11. **The loop is finite.** Request, total, idle-where-meaningful, and maximum-tool-turn bounds from [ADR 019](019-bound-execution-with-separate-measured-limits.md) apply. Reaching `max_tool_turns` is a protocol failure rather than an invented worker answer.

12. **Local cancellation is not remote proof.** `cancel` stops cowork's loop, prevents further local tool execution, and cancels or closes the active HTTP operation. It does not claim that the provider stopped inference, billing, logging, caching, or downstream work.

## Consequences

- Endpoint workers retain native tool use and structured evidence rather than being reduced to text completions.
- New wire shapes require reviewed dialect code and tests, even when their providers use familiar marketing labels.
- Long endpoint conversations may hit a provider context limit because cowork deliberately does not compact them.
- Protocol fidelity does not grant the endpoint arbitrary local tools; [ADR 010](010-limit-endpoint-workers-to-a-snapshotted-tool-authority.md) owns that separate authority decision.
- Remote cancellation and data handling remain bounded by the provider.

## Confirmation

The decision is confirmed when a tool-call finish continues rather than succeeds, a truncation inside HTTP 200 fails under the selected verdict, reasoning and structured errors survive into output evidence, malformed frames are not repaired into another shape, and a non-streaming response is never described as making progress.

## Provenance

Split from the endpoint-loop material in original ADR 001 and the transport abstraction in original ADR 006. Tool authority has been extracted to [ADR 010](010-limit-endpoint-workers-to-a-snapshotted-tool-authority.md), and standing-instruction delivery over this wire is owned by [ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md); this record names only where an endpoint dialect carries the prose.
