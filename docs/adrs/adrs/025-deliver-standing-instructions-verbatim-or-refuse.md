# ADR 025: Deliver standing instructions verbatim or refuse

## Status

Accepted — 2026-08-01

## Purpose

Define how caller-supplied standing prose reaches a worker unaltered on every transport, and require the dispatch to be refused by name where it cannot.

## Context

A caller often needs a worker to carry instructions that are not the task: a house style, a review rubric, a set of constraints that must hold for every turn. Cowork already accepts this prose and delivers it, but the two transports carry it by different mechanisms — a CLI descriptor names an argument or a file, while an endpoint places it in the conversation the relay owns.

The dangerous case is silent partial delivery. A backend with no mechanism to carry the prose can still run the task, and the result looks like an ordinary success. The caller then reads work produced without the constraints they believed were applied, and nothing in the record says so. This is the exact shape [ADR 000](000-define-cowork-v1-as-truthful-dispatch.md) forbids: a true sentence about the wrong subject.

Standing prose is also caller material that cowork writes to disk. Where it is written into a repository the user is working in, it can reach their version control without their asking.

## Decision

1. **Standing instructions are caller-supplied prose, not configuration.** They accompany one dispatch or one role expansion. Configuration selects the mechanism that carries them; it never authors, edits, appends to, or substitutes the text.

2. **Delivery is verbatim or the dispatch is refused by name.** Cowork does not truncate, reformat, summarise, re-encode, or partially deliver standing prose. A backend whose declared mechanism cannot carry the supplied text refuses the dispatch with a diagnostic naming standing delivery as the cause, before the worker starts.

3. **Every transport declares its mechanism.** A CLI descriptor names how prose is carried — a reserved argument, a file path passed to the worker, or a documented equivalent. An endpoint dialect names where the prose enters the conversation under [ADR 009](009-relay-endpoint-protocols-faithfully.md). A backend that declares no mechanism cannot accept standing prose, and says so through [ADR 011](011-report-backend-capabilities-with-provenance.md) rather than failing at dispatch time.

4. **Absence of a mechanism is a capability fact, not a runtime surprise.** Standing support is reported as a tri-state operational capability with provenance, so a caller can discover before dispatching that a backend will refuse.

5. **A standing file is cowork-owned and short-lived.** Where the mechanism is a file, cowork chooses the path, writes it with owner-only permissions, and removes it when the dispatch settles. The worker receives a path, never a copy of the prose in its environment, because [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md) keeps environments constructed and inspectable.

6. **Prose written into a user's repository is protected, or the exposure is reported.** When the standing file must live inside a workspace under version control, cowork ensures the file is ignored by that repository. Where it cannot verify the protection, the dispatch still runs and the record carries an explicit unprotected-standing-file observation.

7. **The unprotected-standing-file warning is durable and survives every ending.** It is written to the dispatch record, not only to a live status frame, and is published by whichever claimant settles the dispatch. A warning that only one of two publication paths carries is a warning that disappears in exactly the runs that end unusually.

8. **Standing prose is not a public tool.** It is an argument to `dispatch`, `follow_up`, and role tools. The ten core tools of [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) do not gain an eleventh member for it.

9. **A role may carry standing prose as part of its template.** [ADR 013](013-surface-roles-as-named-task-template-tools.md) governs rendering; the rendered prose is inspectable before dispatch and is subject to every rule above, including refusal.

10. **Standing prose is retained as dispatch evidence.** What was delivered is recorded under [ADR 020](020-capture-and-retain-worker-output-without-silent-loss.md) so a later reader can tell what constraints the worker actually received, with credential redaction applied as usual.

## Consequences

- A caller can rely on standing instructions having been delivered whenever a dispatch was accepted.
- Backends without a delivery mechanism become visibly unusable for standing work rather than quietly ignoring it.
- Cowork writes one short-lived owner-only file per standing CLI dispatch.
- A repository that cowork cannot inspect produces a warning rather than a refusal, which is a deliberate choice to keep work moving while staying honest.
- Adding a transport means deciding its standing mechanism before it can accept standing prose.

## Confirmation

The decision is confirmed when a backend with no declared mechanism refuses a standing dispatch by name rather than running it; the delivered bytes match the supplied bytes on both transports; the standing file is absent after settlement; a workspace whose ignore status cannot be verified produces a durable unprotected-standing-file observation that is present after both a normal ending and a cancellation; and `capabilities` reports standing support as a tri-state fact before any dispatch is made.

## Provenance

Re-cut from the standing-instruction feature in original ADR 009, its endpoint delivery correction, and the git-protection and dual-publication fixes made while hardening it. The recut package omitted this subject; it is restored here with the delivery-or-refusal rule stated as an invariant rather than as a bug fix.
