# ADR 033: Fix the core tool count at twelve

## Status

**Proposed — 2026-08-13. Not accepted; the owner's decision.**

Would supersede the COUNT in [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clauses 1, 2 and 12, under that ADR's own clause 11 and by the route its clause 12 requires. Every other part of ADR 016 stands, including clause 12's rule itself.

## Purpose

Say out loud that cowork's core surface is twelve tools, and admit `catalogue` and `hands` — which are built, tested and served — into the contract that is supposed to describe it.

## Context

Twelve tools are served. Ten are named by an ADR. Two are not:

```
  dispatch   status   list    capabilities   cancel   wait      ADR 016 c2
  reply      finish   output  resume                            + ADR 031

  catalogue                                            no ADR anywhere
  hands                                                no ADR anywhere
```

`rg -w catalogue docs/ADRs/adrs/` and `rg -w hands docs/ADRs/adrs/` find nothing. The audit of 2026-08-12 recorded this as VIOLATED and named its shape exactly: *"The count went 10→11→12 and each addition rewrote the earlier journey's assertion rather than amending clause 12."* Three journey files are called `TheTenthTool…`, `TheEleventhTool…` and `TheTwelfthToolIsServedWithADeclaredSchemaJourney`, and all three now assert `count == 12`.

**That is precisely the failure clause 12 was written to prevent**, and it says so: *"A feature earning a public tool is a change to this clause, not a consequence of shipping it."* The clause was right; nobody performed it.

Six other records assert a ten-tool core, all of them by pointing at ADR 016 rather than by deciding anything of their own: [024](024-distribute-cowork-as-a-prebuilt-macos-binary.md) c8, [025](025-deliver-standing-instructions-verbatim-or-refuse.md) c8, [026](026-let-a-worker-declare-that-it-stopped-early.md) c4, [027](027-provision-and-tear-down-dispatch-worktrees.md) c10, [028](028-expose-dispatch-history-through-reader-commands.md) c3, [031](031-name-the-conversation-tools-for-liveness.md) c3, and `V1-SCOPE.md`'s fourth binding interpretation. **This is one drift with seven dependants, not seven defects.**

So there are two ways to make the contract and the code agree, and only two:

```
  REMOVE the two tools     the ADR was right and the code drifted
  MOVE the clause          the code was right and the clause did not keep up
```

## Decision

1. **Cowork exposes twelve stable core tools plus zero or more role tools.** The ten of [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 2, under the names [ADR 031](031-name-the-conversation-tools-for-liveness.md) gave two of them, and:

   | Tool | Binding purpose |
   |---|---|
   | `catalogue(backend?) -> rows` | Enumerate the models each configured ENDPOINT says it offers, by contacting it. A listing is what a service offers and never what the caller may run. |
   | `hands(backend) -> row` | Establish whether one named backend can actually write a file, by dispatching a probe and reading the file back. `backend` is required: probing every row is a fleet operation clause 13 forbids. |

2. **The test for a core tool is the QUESTION it answers, not the machinery it needs.** Standing instructions, worktree provisioning and teardown are properties OF a dispatch, so they are arguments to one — that is why clause 12 was right to refuse them a tool each, and it stays right. `catalogue` and `hands` answer a question about a BACKEND, asked before any dispatch exists. **There is no dispatch for them to be an argument to.** A caller choosing a backend holds nothing yet; that is the entire situation they are for.

3. **They are not `capabilities` with a flag, and the difference is what each one COSTS.** `capabilities` LOOKS: it starts no process and records no dispatch. `catalogue` CONTACTS an endpoint and validates the listing it gets back. `hands` RUNS — it dispatches a real probe, spends real time and, against a paid endpoint, real money. Folding either into `capabilities` would make one tool sometimes free and sometimes billable, decided by an argument, with one word for both outcomes. Three verbs, three tools, three vocabularies of failure.

4. **`hands` exists because of a measured defect, and that is what entitles it to be public.** `capabilities` can report a backend reachable and admitted while dispatching to it produces silence: a local CLI row exits 0 having written nothing, and cowork reports success. No reading of a configuration closes that gap — only running something does.

5. **Clause 12's rule survives with its number changed.** The twelve stay twelve. A feature earning a public tool is a change to THIS clause, not a consequence of shipping it, and the next tool needs an ADR before it is served rather than a journey assertion afterwards.

6. **The dependent records are not rewritten.** [024](024-distribute-cowork-as-a-prebuilt-macos-binary.md) c8, [025](025-deliver-standing-instructions-verbatim-or-refuse.md) c8, [026](026-let-a-worker-declare-that-it-stopped-early.md) c4, [027](027-provision-and-tear-down-dispatch-worktrees.md) c10, [028](028-expose-dispatch-history-through-reader-commands.md) c3, [031](031-name-the-conversation-tools-for-liveness.md) c3 and `V1-SCOPE.md`'s interpretation 4 each say "the ten core tools" while deciding something else entirely — that standing is not a tool, that the reader commands are not the MCP surface, that a rename changes no count. **Every one of them means "the core", and none of them is about the number.** This ADR is the mapping, exactly as ADR 031 clause 6 is the mapping for `send` and `follow_up`. Editing accepted records to match a later decision destroys the provenance those records exist to keep.

7. **The protocol version does not move.** [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 11 requires a version change for *"breaking a core tool name or meaning"*, and this breaks neither: nothing is renamed, nothing is removed, and no existing tool's meaning changes. A client pinned to the current version is served everything it already knew plus two names it may ignore. Said explicitly rather than left out, because an omitted version bump and a decided one look identical afterwards.

8. **`V1-SCOPE.md` interpretation 4 is amended in place**, from "the ten stable core operations" to "the twelve stable core operations", and its enumeration gains discovering an endpoint's model listing and probing whether a backend can write. It is a scope document rather than a decision record: it describes the boundary as it stands, so leaving it saying ten would leave the product boundary itself wrong.

## Alternatives rejected

**Remove `catalogue` and `hands`, and keep ten.** This is the reading in which the ADR was right all along, and it was seriously considered. Rejected on three grounds. Both tools are built, have acceptance rows and journeys against the real binary, and carry mutation evidence. `V1-SCOPE.md` says removing a shipped feature is a product decision needing its own record, so this route is not the cheap one — it is the same amount of record-keeping and it also deletes working behaviour. And the questions they answer would not go away: they would come back as flags on `capabilities`, which clause 3 above explains is worse.

**Serve them as reader commands, like `watch` and `timeline`** ([ADR 028](028-expose-dispatch-history-through-reader-commands.md)). Rejected because ADR 028's own distinction cuts the other way: reader commands are *"for a person at a terminal, not for an orchestrating agent"*. Choosing a backend before dispatching is exactly what an orchestrating agent does, and a person at a terminal is the one caller who can already read the configuration themselves.

## Consequences

- The contract and the code agree, and the disagreement is closed by the route clause 12 requires rather than by a journey assertion nobody reviewed.
- The tool list grows by two for every caller, including callers that will never use either.
- Two vocabularies exist in the ADR set for the size of the core, and this ADR is the only bridge between them — the second such bridge, after ADR 031's.
- The rule that a public tool costs an ADR is restored with its credibility intact, which is worth more than the number it names.

## Confirmation

The decision holds when the served tool list is exactly these twelve with no role files present; when `catalogue` and `hands` are each named by an accepted record rather than only by a test; when `V1-SCOPE.md` says twelve; and when a thirteenth tool cannot be served without amending this clause first.

## Provenance

Raised by the conformance audit of 2026-08-12 (`docs/audits/adr-conformance-2026-08-12.md`), which found twelve served against ten decided and named it one drift with six dependants. The count was confirmed on 2026-08-13 by driving the built binary and reading `tools/list`: twelve names, `catalogue` and `hands` among them.
