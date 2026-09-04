# ADR 019: Bound execution with separate measured limits

## Status

Accepted — 2026-08-01

Amended — 2026-09-04. `input_wait_seconds` now bounds a second thing, and the clause that scoped it to an interactive dispatch in `awaiting_input` was written before that thing existed. A worker with the child MCP surface can call `ask_parent`, which stops it where it stands with the dispatch still `running` — so cowork is waiting for a person on a dispatch that is in neither of the states clause 1 and clause 5 name. Clauses 1 and 5 were updated to say what the key measures now, and to say plainly what bounds the case it does NOT cover.

## Purpose

Bound dispatch execution with separate measured limits for observable silence, individual turns, caller input waits, total wall time, endpoint tool loops, and per-process CLI CPU consumption.

## Context

One total deadline was previously used both to detect a dead worker and to limit legitimately long work. It killed a productive run at the exact deadline while the worker was still producing correct output. Conversely, a worker can keep a process alive indefinitely while waiting for input, and an HTTP request can remain silent because its protocol is non-streaming rather than because it is dead.

Each limit must answer one measurable question and use a diagnostic that says only what was observed.

## Decision

1. **V1 has distinct execution bounds:**

   | Bound | Measures | Applies to |
   |---|---|---|
   | `idle_seconds` | elapsed time since observable worker output or endpoint stream activity | protocols that expose meaningful activity |
   | `turn_seconds` | one interactive turn or one endpoint HTTP request | interactive CLI and endpoint requests |
   | `input_wait_seconds` | time cowork may spend waiting for the caller — an interactive dispatch in `awaiting_input`, and (**amended 2026-09-04**) a session's worker stopped in `running` on a question it asked through the child surface | rows declaring a `[cli.<name>.session]` table |
   | `timeout_seconds` | total wall time since dispatch start | every dispatch |
   | `max_tool_turns` | number of endpoint tool-call continuations | endpoint loops |
   | `cpu_seconds` | per-process CPU time inherited by a CLI child | CLI processes only |

2. **Silence is not progress.** Only worker-origin payload that the selected protocol defines as activity resets `idle_seconds`; process liveness, TCP traffic, headers, keepalive frames, empty frames, cowork acknowledgements, and cowork-generated tool results do not. Cowork reports only the observed activity and never claims useful progress.

3. **Idle limits apply only when the protocol makes silence meaningful.** A framed or streaming CLI can have a default idle limit. A raw one-shot CLI or non-streaming HTTP response is silent by design and has no implicit idle limit; it remains bounded by turn and total deadlines.

4. **The total deadline is a safety ceiling, not a work budget.** It applies across the whole dispatch, including interactive turns and endpoint tool loops. Long productive work may run until that ceiling; callers should configure it deliberately for the backend.

5. **An interactive wait for the caller has its own finite lease.** When `input_wait_seconds` expires, the dispatch ends `timed_out` with an input-wait diagnostic. It is not described as worker silence because the worker is intentionally waiting.

   **AMENDED 2026-09-04. The same lease covers a worker stopped on its own question, and only where a row declared one.** A worker holding the child MCP surface may call `ask_parent`, which stops it with the dispatch still `running` — cowork is waiting for a person in a state this clause did not name. That wait is bounded by `input_wait_seconds` on the same terms and ends the same way, because it is the same thing being measured: how long cowork will wait for the caller.

   **And where the key is unreadable, the bound is `timeout_seconds` and nothing else.** `input_wait_seconds` is read only inside a `[cli.<name>.session]` table, so a ONE-SHOT row that has no such table declares no input lease however long its worker waits — and a one-shot worker is the one most likely to need the tool, because it has no turn structure to hand a question back through. Such a dispatch is bounded by the row's total ceiling, or by nothing at all where the row declared none, which is exactly what clause 4 already says a row with no ceiling means. Stated here rather than left implicit, because the implementation comment that claimed the input lease as this case's backstop was wrong for a day.

6. **Endpoint requests have both per-request and total bounds.** A request that exceeds `turn_seconds` ends the dispatch `timed_out`; the total deadline can end a sequence of individually healthy requests. Reaching `max_tool_turns` is a protocol failure (`endpoint.turn-limit`), not a timeout.

7. **`wait(id, timeout)` is not a worker limit.** It bounds only how long the orchestrator's MCP call blocks. Expiry returns the current live state and never cancels the dispatch.

8. **CLI CPU limits are an ordinary-runaway guard, not total containment.** The limit is applied in the child before `exec`. On Darwin, `SIGXCPU` can be caught or ignored, so `cpu_seconds` is reported as a configured kernel guard and the wall deadline remains the final bound for the supervised process.

9. **Explicit limits outrank defaults.** Defaults may stand down to avoid creating an incoherent combination with a user value. Explicit negative, zero where disallowed, or internally contradictory limits are refused at configuration load.

10. **Worker completion wins races according to [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md).** A process or protocol that completed before the timer claimed the ending keeps its real outcome.

11. **Diagnostics name the measurement.** Stable forms include `idle=`, `turn_timeout=`, `input_wait=`, `deadline=`, `tool_turns=`, and `cpu_limit=`. They do not say hung, stuck, wedged, runaway, or progressing.

12. **Memory, file-size, descriptor, and machine-wide concurrency limits are not accepted v1 guarantees.** They require defensible values and separate decisions; cowork does not claim they are enforced.

## Consequences

- Productive long work is not killed merely for exceeding an idle-oriented number.
- Silent protocols are bounded honestly by request and total time rather than a fake liveness signal.
- Interactive workers cannot wait forever for a caller that disappeared.
- Endpoint loops and requests have explicit finite bounds.
- An ignored Darwin CPU signal remains a documented limit rather than a false kernel guarantee.

## Confirmation

The decision is confirmed when continuous output prevents an idle timeout but not the total deadline, a silent one-shot worker receives no implicit idle fuse, `wait` expiry leaves the worker running, an abandoned interactive wait ends on its own lease, and every timeout diagnostic names the measured clock.

## Provenance

Re-cut primarily from original ADR 010 and the resource-limit rule in original ADR 003, extended to close the original endpoint and interactive-input gaps while staying within the v1 timeout feature.
