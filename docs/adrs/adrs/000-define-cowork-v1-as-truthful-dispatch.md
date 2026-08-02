# ADR 000: Define cowork v1 as truthful dispatch

## Status

Accepted — 2026-08-01

## Purpose

Define cowork v1 as a tool that dispatches one explicitly chosen worker, manages that dispatch, and reports what happened without choosing, grading, or orchestrating work on the caller's behalf.

## Context

Cowork is a Swift MCP server used by an orchestrating AI agent. It can launch a configured CLI coding agent or call a configured model endpoint, keep track of the resulting dispatch, and expose enough evidence for the orchestrator to decide what to do next.

A dispatcher attracts adjacent features quickly: model selection, rankings, workflow graphs, retry policies, context management, worktree automation, budgets, fleets, and evaluation. Each may be useful, but accepting them implicitly would erase the boundary that makes cowork understandable and auditable.

The v1 product boundary is now explicit:

- dispatch workers through a CLI process or an HTTP endpoint;
- manage live dispatches, including cancellation, messaging, finishing an interactive session, and follow-up;
- enumerate configured workers and their capabilities;
- declare workers in configuration;
- give a worker a workspace or explicitly run without one;
- expose named task-template roles as tools;
- let a project select named backend profiles; and
- bound execution with timeout mechanics.

## Decision

1. **One dispatch targets one backend and has one lifecycle.** Cowork does not create a workflow object, fleet object, jury, team, or other aggregate runtime concept.

2. **The caller chooses the backend.** Cowork supplies capability and availability facts but never ranks, scores, recommends, routes, falls back, races, or silently substitutes one backend for another.

3. **Cowork reports evidence, not task quality.** A successful dispatch means the selected backend completed according to its declared protocol or configured verdict rule. It does not mean the answer was correct, useful, complete, or safe. [ADR 001](001-define-coworks-evidence-and-truth-model.md) owns that distinction.

4. **Cowork is a messenger, not an agent harness.** It carries a task, protocol messages, tool results, and a worker's output. It does not compact or summarise a worker's context, rewrite a task to improve it, decide which tools the worker ought to use, or retry because it dislikes an answer.

5. **Roles do not make cowork an opinionated orchestrator.** A role is caller-controlled template data. Cowork validates its declared slots, renders it mechanically, and dispatches the result. Cowork does not author the role, select one automatically, or let a role select a backend.

6. **Safety enforcement is within scope.** Refusing an invalid configuration, limiting authority, cancelling a process tree, and reporting a timeout are management of a dispatch, not opinions about the work.

7. **The following are outside v1 and require a later ADR that explicitly expands this record:**

   - automatic model or worker selection, ranking, cost optimisation, fallback, hedging, or answer grading;
   - workflow languages, fleet state, schedulers, queues, budgets, quotas, or marketplaces;
   - model-context compaction, memory, or prompt-repair machinery;
   - machine-wide backend concurrency arbitration;
   - a public event-tail format that other programs may depend on; and
   - a multi-user service, or any listener reachable from outside this machine.

   Two entries left this list with [ADR 029](029-run-one-resident-cowork-station-per-user.md). A dispatch outliving the client that started it is now ordinary behaviour, because the station accepted it and the station owns it. And cowork now installs a resident per-user service — which was previously refused as a daemon, and is accepted because coordinating several unaware servers through a filesystem proved to cost more than running one.

   Standing instructions, worker-declared early stops, worktree provisioning and teardown, project-declared backends, and the reader commands are **in** v1 and owned by [ADR 025](025-deliver-standing-instructions-verbatim-or-refuse.md), [ADR 026](026-let-a-worker-declare-that-it-stopped-early.md), [ADR 027](027-provision-and-tear-down-dispatch-worktrees.md), [ADR 004](004-bound-configuration-authority-by-origin.md), and [ADR 028](028-expose-dispatch-history-through-reader-commands.md). Each ships today. Excluding a shipped feature is a removal, and a removal needs its own decision rather than arriving as a side effect of reorganising the records.

8. **A future change belongs only when it can be stated as dispatching work or managing an existing dispatch.** Anything else must supersede this ADR rather than being smuggled in as an implementation detail.

## Consequences

- The product has a practical refusal test and a stable v1 boundary.
- Capability differences remain visible to callers rather than being hidden behind a false uniform interface.
- Callers carry the responsibility for choosing a worker and judging its result.
- Some useful ideas are deliberately deferred even when the implementation could support them.
- The role feature remains useful without creating a second orchestration runtime.

## Confirmation

This decision holds when a reviewer can describe every accepted public feature as either starting one dispatch, observing or controlling that dispatch, declaring available backends, constraining their authority, or mechanically preparing one task for dispatch.

It is violated if cowork begins choosing the worker, judging the answer, managing multi-dispatch workflow state, or keeping jobs alive after the orchestrator has gone.

## Provenance

Re-cut from original ADR 000 and the core/sugar boundary in original ADR 002, constrained by the supplied v1 feature list. The original early-stop, standing-instruction, fleet, worktree-lifecycle, concurrency, and public-reader decisions are intentionally not carried into v1.
