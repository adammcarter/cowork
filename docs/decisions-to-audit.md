# Decisions to audit

Places where an ADR was obviously wrong, silent, or in conflict with another,
and a decision was made anyway so the work could continue. Each entry says what
the ADR says, what was decided instead, and what changes if the audit
disagrees.

Nothing here is settled. An entry either becomes an ADR amendment or gets
reverted.

---

## 1. Dispatch blocks until the work finishes

**Decided:** 2026-08-03, before the first vertical slice.

**What the ADRs say.** ADR 016 clause 2 gives `dispatch(task, backend,
workspace, interactive?) -> id`, and clause 3 requires an opaque identifier to
come back promptly while the work runs elsewhere. The pre-reset acceptance row
`dispatch.start.identifier_returns_while_the_work_runs_elsewhere` says the same
thing: the dispatch is still in flight when the call returns.

**What was decided.** For this slice, the MCP `dispatch` call **blocks** until
the worker exits, then returns. The dispatch is still recorded, still settles
to a terminal state, and is still readable afterwards by `status` — but the
caller waits rather than polling.

**The signature stays the ADR's.** `dispatch` returns the identifier, not the
outcome; the outcome is read with `status`, exactly as clause 2 lays out.
Blocking therefore describes only *when* the call returns, never *what* it
returns. That keeps the deviation to one line of behaviour instead of a shape
every later tool would copy — and makes going asynchronous a change to where
the waiting happens, not a change to the contract, the tests, or the callers.

**Why.** The asynchronous contract only pays for itself once there is something
that outlives the call to own the running worker. That is the resident station
(ADR 029), which is far larger than this slice. Blocking is the honest small
version: it needs no owner, and it makes the first end-to-end journey a thing a
person can watch in one call.

**What changes if the audit disagrees.** The dispatcher returns after the
record is written and hands the running worker to something that waits — that
owner is the seam the blocking version deliberately does not build. Everything
else (descriptor, record lifecycle, at-most-once settle, `status`) is unchanged
either way, which is why this is safe to decide now and revisit later.

**Not claimed meanwhile.** "Keeps a dispatch alive after its caller exits"
(ADR 029) stays a loudly failing test. Blocking must not be allowed to look
like it satisfies that.
