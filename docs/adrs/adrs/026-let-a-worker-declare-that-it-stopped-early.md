# ADR 026: Let a worker declare that it stopped early

## Status

Accepted — 2026-08-01

## Purpose

Add two declared terminal states so a worker that stopped for a question or a missing grant is distinguishable from one that finished or failed.

## Context

A worker that stops because it needs a decision, and a worker that stops because it lacks access, both end. With a two-state vocabulary each is reported as `succeeded` or `failed` depending only on how the process exited — which tells the orchestrator nothing about what to do next. The orchestrator then re-reads prose to guess, which is the inference [ADR 001](001-define-coworks-evidence-and-truth-model.md) exists to prevent.

The distinction is not cosmetic: the two situations need different responses. A question is answered by continuing the same context. A missing grant needs the grant to change before any continuation is worth starting.

These states are also not the live interactive one. A worker that declared a turn's outcome and is still running, warm, waiting for a message, has not ended; that is `awaiting_input` under [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md). `needs_input` and `blocked` describe a worker that is gone.

## Decision

1. **The terminal vocabulary gains two declared members.** `needs_input` means the worker stopped because it needs a decision or a fact. `blocked` means it stopped because it lacked access or a capability. Both are terminal: the worker has exited.

2. **A declared state is never an inferred one.** Cowork reports `needs_input` or `blocked` only where the worker said so. Absent any declaration, a clean finish remains `succeeded` and a dirty one remains `failed`. No dispatch is reclassified by reading its output, and no natural-language marker is recognised.

3. **The declaration channel is a structured call, not prose.** A worker declares by calling a tool cowork offers it, supplying its reason and, for `needs_input`, its question. A formatting convention the model must remember through a long run fails silently late in exactly the runs that most need it.

4. **The declaration surface is offered to the worker, not to the orchestrator.** It is not an eleventh member of the ten core tools in [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md). It is disclosed to the worker alongside the lineage environment it already inherits.

5. **Native declarations map through the same closed verdict rules.** Where a wire already carries a richer stop reason, it maps to these states through the reviewed rules of [ADR 007](007-configure-cli-workers-with-declarative-descriptors.md) and [ADR 009](009-relay-endpoint-protocols-faithfully.md), selected by configuration and never authored by it.

6. **A backend that cannot declare is not penalised.** Where no channel exists, the backend keeps the two-state vocabulary and reports that it lacks the capability, rather than having an unused capability reported as one it has.

7. **`needs_input` is answerable by continuation; `blocked` is not.** A `needs_input` dispatch carries its question and is answered with `follow_up`, which continues the context with the new information. `follow_up` on a `blocked` dispatch is refused by name, because what must change is the grant, not the context.

8. **A declaration is subject to the ordinary terminal race.** It is one claimant among cancellation, timeout, and owner loss. [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) decides which claim wins; a declaration never overrides a claim already committed.

9. **An unreadable declaration is not an absent one.** A declaration that arrives malformed, truncated, or in a shape the reader cannot use is reported as a declaration that could not be read. It never silently degrades to `succeeded` or `failed`.

10. **The declaration carries no authority.** It changes the reported state and nothing else. It does not extend a deadline, widen a workspace, alter containment, or grant a capability.

## Consequences

- An orchestrator can route on the outcome instead of re-reading prose.
- `succeeded` means more than it did, because two of its former inhabitants have moved out.
- Backends that cannot reach cowork keep working and say what they cannot do.
- Cowork still never grades work: it reports what the worker declared, not whether the declaration was justified.
- A second channel exists from worker to cowork, and its failure modes need their own coverage.

## Confirmation

The decision is confirmed when a worker that declares `needs_input` is answerable by `follow_up` and one that declares `blocked` is refused by name; a worker that declares nothing still reports the old two states; a malformed declaration reports as unreadable rather than defaulting; a declaration racing a cancellation loses to the committed claim; and a backend with no declaration channel reports that capability as absent rather than unused.

## Provenance

Re-cut from original ADR 008 in full, including its `awaiting_input` distinction, its structured-channel argument, and its `follow_up` relationship. The recut package omitted the feature and kept only its declaration-versus-inference principle; the feature is restored here, with the unreadable-declaration rule added from a verified finding.
