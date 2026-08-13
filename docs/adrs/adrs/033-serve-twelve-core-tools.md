# ADR 033: Serve twelve core tools

## Status

Accepted — 2026-08-13

Supersedes the count in [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clauses 1 and 12, under that ADR's own clause 12. Every other part of ADR 016 stands, including clause 13's refusal of fleet, ranking and event-tail tools.

## Purpose

Record that the core MCP surface is twelve tools rather than ten, by admitting `catalogue` and `hands` to it, so the published contract and the served list state the same number.

## Context

[ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 1 accepted ten core tools and clause 12 closed the count: *"The ten tools stay ten... A feature earning a public tool is a change to this clause, not a consequence of shipping it."*

Two tools were then shipped. `catalogue` and `hands` are served today, each with a declared schema, a description written for a calling model, and its own acceptance journey. Neither is authorised by any record, and clause 12 anticipated exactly that: it did not say such a tool must be removed, it said the clause must change.

The drift is visible in the suite rather than hidden by it. Three journeys — `TheTenthToolIsServedWithADeclaredSchemaJourney`, `TheEleventhToolIsServedWithADeclaredSchemaJourney` and `TheTwelfthToolIsServedWithADeclaredSchemaJourney` — all now assert `toolNames.count == 12`. The count went ten to eleven to twelve, and each addition rewrote the earlier journey's assertion rather than amending the record. The tests were kept honest; the record was not.

Removing the two was considered and declined. [ADR 000](000-define-cowork-v1-as-truthful-dispatch.md) clause 7 is explicit that *"excluding a shipped feature is a removal, and a removal needs its own decision rather than arriving as a side effect of reorganising the records"*. Deleting two working tools to make a number match would be exactly that side effect, and it would cost a caller two capabilities to buy the record a word.

## Decision

1. **The core surface is twelve stable tools plus zero or more role tools.** The ten of [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 2 are unchanged in name, argument, return and refusal. This record adds two and changes nothing else about any of them.

2. **The two added tools are:**

   | Tool | Binding purpose |
   |---|---|
   | `catalogue(backend?) -> rows` | Which models each visible endpoint says it offers, read live from the endpoint's own listing, with a word for the endpoint that did not answer. |
   | `hands(backend) -> verdict` | Whether one named backend can write a file, established by dispatching a probe and reading the named path back. |

3. **Both are inside the [ADR 000](000-define-cowork-v1-as-truthful-dispatch.md) boundary, and that is why they are admitted rather than excused.** `catalogue` enumerates what a configured backend offers, which is the boundary's own *"enumerate configured workers and their capabilities"*. `hands` starts one ordinary dispatch against one caller-named backend and reports what was observed, which is the boundary's *"dispatch workers"*. Neither ranks, scores, recommends, routes, retries, or grades an answer, so [ADR 000](000-define-cowork-v1-as-truthful-dispatch.md) clause 2 is untouched and ADR 000 does not need superseding.

4. **`hands` reports an observation and never a capability upgrade.** `proven` means a file at the path cowork named carried the nonce cowork chose. `not_proven` means the probe ran and no such file came back, and is never promoted to "cannot" or "absent" — the distinction [ADR 001](001-define-coworks-evidence-and-truth-model.md) clause 7 requires between an unknown and a negative. `not_possible` and `not_attempted` name the endpoint and the already-refused row respectively.

5. **Neither tool may probe every row.** `hands` requires `backend`, because probing all of them spends real time and real money and is the fleet operation [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 13 refuses. `catalogue` leaves `backend` optional because contacting each endpoint for its own listing is enumeration rather than dispatch, and narrowing it narrows the contact too — one backend means one credential resolved and one connection opened.

6. **The test for a core tool is the QUESTION it answers, not the machinery it needs.** Standing instructions, worktree provisioning and teardown are properties OF a dispatch, so they are arguments to one — that is why [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 12 was right to refuse them a tool each, and it stays right. `catalogue` and `hands` answer a question about a BACKEND, asked before any dispatch exists. **There is no dispatch for them to be an argument to.** A caller choosing a backend holds nothing yet; that is the entire situation they are for.

7. **They are not `capabilities` with a flag, and the difference is what each one COSTS.** `capabilities` LOOKS: it starts no process and records no dispatch. `catalogue` CONTACTS an endpoint and validates the listing it gets back. `hands` RUNS — it dispatches a real probe, spends real time and, against a paid endpoint, real money. Folding either into `capabilities` would make one tool sometimes free and sometimes billable, decided by an argument, with one word for both outcomes. Three verbs, three tools, three vocabularies of failure.

8. **Twelve is now the closed count, and it closes the same way ten did.** A thirteenth tool is a change to this clause, not a consequence of shipping it. The count is asserted by a named test so that a tool added or lost by accident is a failure rather than a surprise.

9. **Prose in earlier accepted records is not rewritten.** [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 12, [ADR 024](024-distribute-cowork-as-a-prebuilt-macos-binary.md) clause 8, [ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md) clause 8, [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md) clause 4, [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md) clause 10, [ADR 028](028-expose-dispatch-history-through-reader-commands.md) clause 3 and [ADR 031](031-name-the-conversation-tools-for-liveness.md) clause 3 each say "ten". They continue to mean "the core tools, which are not gained by the feature this clause is about", and this record is the mapping. Editing them to match would destroy the provenance those records exist to keep — the convention [ADR 031](031-name-the-conversation-tools-for-liveness.md) clause 6 established for the same reason.

10. **This record adds no argument, return or refusal to any of the ten.** It is a change to the count and to nothing else. A behavioural change to any core tool belongs to the decision that introduces it.

## Consequences

- The published contract and the served tool list state the same number, which is the first thing a calling model reads and the last place a mismatch should live.
- Six records now say "ten" and mean the ten they were written about; a reader needs this record to reconcile them, which is the cost of not rewriting accepted prose.
- Admitting two tools by amendment rather than deleting them keeps a capability a caller already depends on, and keeps the removal rule in ADR 000 clause 7 meaningful.
- The count remains a closed decision, so the next tool costs a record rather than a commit.

## Confirmation

The decision is confirmed when the served tool list is exactly `dispatch`, `status`, `cancel`, `list`, `capabilities`, `catalogue`, `hands`, `wait`, `reply`, `finish`, `output` and `resume`; when a thirteenth tool or the loss of any of the twelve fails a named test rather than passing quietly; when `hands` refuses an invocation that supplies no `backend`; and when deleting every role file leaves exactly those twelve.

`TheTwelfthToolIsServedWithADeclaredSchemaJourney` holds the count and the `hands` schema, and `TheTenthToolIsServedWithADeclaredSchemaJourney` and `TheEleventhToolIsServedWithADeclaredSchemaJourney` hold it beside them.

## Provenance

Raised by the ADR conformance re-derivation of 2026-08-13, which measured twelve tools served against ten decided and found no record authorising `catalogue` or `hands`. The route taken is the one [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 12 names for itself, and the non-rewriting convention in clause 7 above is [ADR 031](031-name-the-conversation-tools-for-liveness.md) clause 6's, applied to a count rather than to two names.
