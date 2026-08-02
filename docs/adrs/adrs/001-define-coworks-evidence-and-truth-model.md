# ADR 001: Define cowork's evidence and truth model

## Status

Accepted — 2026-08-01

## Purpose

Define exactly what cowork may claim from worker declarations, transport observations, configuration assertions, and facts it could not verify.

## Context

Cowork's value depends on not turning weak evidence into a strong claim. An HTTP 200 can contain a truncated model response. A CLI process can exit zero after doing no useful work. A descriptor can assert that a binary supports a live session without cowork having observed the binary honour that protocol. Process cleanup can fail even though the worker itself completed successfully.

Those facts must not be folded into one overloaded word such as “success”. The set needs one canonical evidence model so that lifecycle, capabilities, timeouts, containment, and status reporting do not each invent their own standard of truth.

## Decision

1. **Cowork recognises four evidence classes.** They are kept distinct in records and diagnostics:

   | Evidence class | Examples | What cowork may say |
   |---|---|---|
   | Cowork observation | process exit, signal, HTTP status, bytes received, elapsed silence, a failed filesystem write | the observation occurred |
   | Worker or protocol declaration | structured result, finish reason, stop reason, provider error object | the worker or protocol declared it |
   | Configuration assertion | a descriptor names a session wire or continuation mechanism | the user configured the capability |
   | Caller judgement | whether the answer is correct, adequate, safe, or worth using | nothing; this remains outside cowork |

2. **A structured worker declaration outranks a generic transport success signal where the selected protocol defines one.** HTTP 200 with a truncation finish reason is not success. A CLI process exiting zero after emitting a declared failure is not success.

3. **Where a protocol supplies no structured outcome, cowork uses the configured transport verdict and labels its strength.** An exit-code-only CLI row may map zero to `succeeded` and non-zero to `failed`, but its capability and dispatch record state that this is an exit-code verdict, not proof that the task was completed.

4. **Configuration selects only reviewed evidence rules.** A descriptor may choose a named, closed verdict strategy. It may not author an expression such as “field X equals Y means success”, because configuration must not be able to redefine failure as success.

5. **`succeeded` never means “the work is correct”.** It means only that the selected verdict rule observed a successful protocol ending. Cowork returns the worker's output so the caller can judge it.

6. **Independent facts stay independent.** A dispatch record has separate fields for:

   - worker outcome;
   - lifecycle state;
   - containment result;
   - workspace grant and enforcement semantics;
   - control-channel result;
   - output completeness and redaction;
   - persistence faults; and
   - capability provenance.

   A containment or output fault does not rewrite a genuine worker success as failure, and a successful worker result does not erase a control, containment, output, or persistence fault.

7. **Unknown is reported as unknown.** If cowork did not perform a containment check, the result is `unchecked`, not `clean`. If output settlement has not completed, it is `pending`, not complete. If availability could not be probed, it is `unknown` or `unavailable` with the observed diagnostic, not assumed available. If a configured session protocol has not been exercised, its support is `configured`, not `proven`.

8. **Measurements are not diagnoses.** Cowork may report `idle=900s`, `deadline=86400s`, or `cpu_limit=600s`. It does not report “hung”, “stuck”, “making progress”, or “runaway” because those are interpretations it cannot observe.

9. **Provider and worker diagnostics are preserved where safe.** Structured provider error codes, messages, finish reasons, tool-call continuations, process signals, and selected verdict names are retained. Secrets and credential values are never retained.

10. **A final claim identifies its source.** Status and capability output use stable provenance values such as `observed`, `worker_declared`, `protocol_derived`, `configured`, and `unchecked` rather than forcing callers to infer confidence from prose.

11. **Cowork does not infer a terminal state from natural-language output.** [ADR 018](018-define-the-dispatch-lifecycle-and-ending-races.md) owns the lifecycle and enumerates its states; this record does not restate them. The rule here is about *inference*: `needs_input` and `blocked` exist ([ADR 026](026-let-a-worker-declare-that-it-stopped-early.md)) and are reached **only** by a structured worker declaration. Prose that asks a question, or says it is blocked, remains output for the caller to interpret and never moves the dispatch.

## Consequences

- Callers can distinguish a worker's claim, the operating system's observation, and a user's configuration assertion.
- Some backends expose weaker success evidence than others, and capability output must make that uncomfortable difference visible.
- Diagnostics are more verbose than a single success Boolean but materially safer to automate against.
- Cowork can be truthful about partial control: the worker may succeed while cleanup remains faulty or unverified.

## Confirmation

The decision is confirmed by tests in which:

- HTTP 200 plus a truncation finish reason ends `failed`;
- a declared CLI failure outranks exit code zero;
- an exit-code-only backend is labelled as such;
- a containment fault remains visible beside the worker outcome; and
- no status or timeout message claims semantic progress or task correctness.

## Provenance

Re-cut from the outcome rules in original ADRs 000 and 001; containment distinctions in original ADR 003; configured-verdict and provenance rules in original ADR 007; and the measurement language in original ADR 010. Original ADRs 008 and 009 inform the distinction between declaration, delivery, and inference, but their features are outside v1.
