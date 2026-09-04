# ADR 026: Let a worker declare that it stopped early

## Status

Accepted — 2026-08-01

Amended — 2026-09-04. The declaration vocabulary gains `succeeded` and `failed`, and a declaration gains a list of what the worker produced. Clauses 1 and 2 were updated to match and clause 11 was added. The reason is stated where it belongs, in clause 1: the channel could describe only a worker that stopped SHORT, so a worker that finished had no way to say so, no way to say how it went, and no way at all to say what it left behind — and a parent then read prose to find out, which is the inference this record exists to prevent, one layer up.

## Purpose

Add two declared terminal states so a worker that stopped for a question or a missing grant is distinguishable from one that finished or failed.

## Context

A worker that stops because it needs a decision, and a worker that stops because it lacks access, both end. With a two-state vocabulary each is reported as `succeeded` or `failed` depending only on how the process exited — which tells the orchestrator nothing about what to do next. The orchestrator then re-reads prose to guess, which is the inference [ADR 001](001-define-coworks-evidence-and-truth-model.md) exists to prevent.

The distinction is not cosmetic: the two situations need different responses. A question is answered by continuing the same context. A missing grant needs the grant to change before any continuation is worth starting.

These states are also not the live interactive one. A worker that declared a turn's outcome and is still running, warm, waiting for a message, has not ended; that is `awaiting_input` under [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md). `needs_input` and `blocked` describe a worker that is gone.

## Decision

1. **The terminal vocabulary gains two declared members.** `needs_input` means the worker stopped because it needs a decision or a fact. `blocked` means it stopped because it lacked access or a capability. Both are terminal: the worker has exited.

   **AMENDED 2026-09-04. The DECLARATION vocabulary is four outcomes, not two.** A worker may also declare `succeeded` or `failed`. Until then the channel could describe only a worker that stopped short, which made it a channel for bad news: a worker that finished its work had no way to say so and no way to say how it went. The two additions are not two more terminal states — the lifecycle still has six — they are two more things a worker may SAY, about states cowork can also reach on its own. Clause 11 governs what a declaration may carry alongside them, and clause 2 governs what cowork does with them.

2. **A declared state is never an inferred one.** Cowork reports `needs_input` or `blocked` only where the worker said so. Absent any declaration, a clean finish remains `succeeded` and a dirty one remains `failed`. No dispatch is reclassified by reading its output, and no natural-language marker is recognised.

   **AMENDED 2026-09-04, and the amendment is about the two new words rather than these two.** `needs_input` and `blocked` still beat the exit status outright: only the worker can tell a question from a failure, and nothing else observed is evidence about that. A declared `succeeded` or `failed` is **weighed against how the process actually stopped**, never believed over it:

   ```text
     declared succeeded + clean exit      succeeded, strength `declared`
     declared succeeded + nonzero/signal  failed, strength `declared`,
                                          `declare.contradiction` NAMED
     declared failed    + any exit        failed, strength `declared`
   ```

   The asymmetry is the point and it is the same one [ADR 007](007-configure-cli-workers-with-declarative-descriptors.md)'s `stream_json_result` rule already makes: a worker's claim to have FAILED is better evidence than a shell that exited tidily around it, and a worker's claim to have SUCCEEDED must not be able to hide the crash that produced it. Where the two witnesses disagree, neither is chosen quietly — the state is the worse of the two and the disagreement is on the record.

3. **The declaration channel is a structured call, not prose.** A worker declares by calling a tool cowork offers it, supplying its reason and, for `needs_input`, its question. A formatting convention the model must remember through a long run fails silently late in exactly the runs that most need it.

4. **The declaration surface is offered to the worker, not to the orchestrator.** It is not an eleventh member of the ten core tools in [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md). It is disclosed to the worker alongside the lineage environment it already inherits.

5. **Native declarations map through the same closed verdict rules.** Where a wire already carries a richer stop reason, it maps to these states through the reviewed rules of [ADR 007](007-configure-cli-workers-with-declarative-descriptors.md) and [ADR 009](009-relay-endpoint-protocols-faithfully.md), selected by configuration and never authored by it.

6. **A backend that cannot declare is not penalised.** Where no channel exists, the backend keeps the two-state vocabulary and reports that it lacks the capability, rather than having an unused capability reported as one it has.

7. **`needs_input` is answerable by continuation; `blocked` is not.** A `needs_input` dispatch carries its question and is answered with `follow_up`, which continues the context with the new information. `follow_up` on a `blocked` dispatch is refused by name, because what must change is the grant, not the context.

8. **A declaration is subject to the ordinary terminal race.** It is one claimant among cancellation, timeout, and owner loss. [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) decides which claim wins; a declaration never overrides a claim already committed.

9. **An unreadable declaration is not an absent one.** A declaration that arrives malformed, truncated, or in a shape the reader cannot use is reported as a declaration that could not be read. It never silently degrades to `succeeded` or `failed`.

10. **The declaration carries no authority.** It changes the reported state and nothing else. It does not extend a deadline, widen a workspace, alter containment, or grant a capability.

    This includes ending the dispatch. **Declaring is not terminating** — the worker keeps running until it exits, and the station settles then (ADR 018 clauses 4 and 5). A worker that could end its own dispatch by saying it had would be a second terminal claimant with the best possible view of its own case, which is the exact race clause 4 of that record exists to remove.

11. **ADDED 2026-09-04. A declaration may carry what the worker PRODUCED, and it is bounded.** A statement may list what the run left behind — a file written, a branch pushed, a finding worth carrying forward — each entry a name and a detail. The list is optional and an empty one is a real answer; absence on a statement written before this existed is history and never damage.

    The list is subject to the same discipline as every other field a worker supplies, and for the same reason: it flows verbatim into the record and out through every reader of it. A count bound and a per-field bound both apply, and **a statement past either is refused BY NAME rather than truncated**. Truncation is specifically wrong here: a shortened list reads exactly like a complete one, so a worker would be told it had reported things nobody will ever see.

    The bounds are enforced wherever the channel is WRITTEN and again wherever it is READ. A worker may still write the file itself, which is what every worker did before a tool existed, so a bound held at only one door is not a bound.

## Consequences

- An orchestrator can route on the outcome instead of re-reading prose.
- `succeeded` means more than it did, because two of its former inhabitants have moved out.
- Backends that cannot reach cowork keep working and say what they cannot do.
- Cowork still never grades work: it reports what the worker declared, not whether the declaration was justified.
- A second channel exists from worker to cowork, and its failure modes need their own coverage.

## Confirmation

The decision is confirmed when a worker that declares `needs_input` is answerable by `follow_up` and one that declares `blocked` is refused by name; a worker that declares nothing still reports the old two states; a malformed declaration reports as unreadable rather than defaulting; a declaration racing a cancellation loses to the committed claim; and a backend with no declaration channel reports that capability as absent rather than unused.

Clauses 1, 2, 10 and 11 are confirmed against the built binary when a worker that declares `succeeded` and exits zero reports `succeeded (declared)` rather than `succeeded (exit_code_only)`; when the same worker exiting nonzero reports `failed` with the contradiction named; when a worker that declares `failed` and exits zero reports `failed`; when a worker prints a line AFTER the declaring call and that line reaches the caller, proving the call recorded rather than terminated; when a second declaration is refused by name and the first still stands; and when a list past the count bound is refused by name with nothing partial kept.

## Provenance

Re-cut from original ADR 008 in full, including its `awaiting_input` distinction, its structured-channel argument, and its `follow_up` relationship. The recut package omitted the feature and kept only its declaration-versus-inference principle; the feature is restored here, with the unreadable-declaration rule added from a verified finding.
