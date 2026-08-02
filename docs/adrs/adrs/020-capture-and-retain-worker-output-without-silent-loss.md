# ADR 020: Capture and retain worker output without silent loss

## Status

Accepted — 2026-08-01

## Purpose

Capture worker output and protocol evidence in bounded per-dispatch storage, expose it incrementally, and make every redaction, omission, or retention limit explicit.

## Context

`output` is how the caller judges work, while lifecycle decisions may depend on structured fields embedded in the same CLI or endpoint wire. Worker output can be arbitrarily large, binary, split across stdout and stderr, or still arriving when the caller asks for it. Returning one unbounded MCP response is unsafe; silently truncating it would violate cowork's truth model.

Retention and protocol parsing also have different jobs. Cowork must keep draining a child's pipes so the child does not deadlock even after the configured retention budget is exhausted, and it must continue parsing a terminal declaration even when it cannot retain every transcript byte.

## Decision

1. **Output is stored per dispatch, and only its guardian writes it.** Bulk worker and protocol evidence never goes inline into shared state or into the lifecycle log of [ADR 030](030-maintain-a-private-station-written-lifecycle-log.md), which may carry only bounded non-secret metadata and an opaque dispatch reference. A guardian may write its own dispatch's evidence and observation journal; it may not write lifecycle state or the lifecycle log. Sensitive output files live under the protected dispatch directory and are not exposed by filesystem path through the MCP contract.

2. **Cowork preserves distinct evidence channels.** For a CLI it separately captures stdout, stderr, reviewed protocol frames, and the canonical declared result. For an endpoint it captures model messages, tool calls, tool results, reasoning or protocol metadata where exposed, provider errors, and the canonical terminal result. It does not flatten those into one invented prose transcript.

3. **Protocol parsing and retention are separate consumers.** Cowork continues draining and parsing the transport after a retention limit is reached. The verdict parser may still observe a later structured ending even when some transcript bytes cannot be retained.

4. **Every dispatch has explicit output budgets.** Trusted global configuration supplies bounded defaults and permitted overrides for retained transcript bytes, individual entry size, and one `output` response page. Invalid or incoherent values fail configuration loading. These are cowork-retention bounds, not claims that the worker itself cannot write files elsewhere.

5. **No retention loss is silent.** When a budget is reached, cowork records `output_complete=false`, the retained byte and entry counts, the first loss reason, and discarded byte counts where observable. An oversized atomic field is replaced by a typed marker carrying its original byte count and loss reason rather than shortened into misleading content; cowork does not publish a content digest that could reveal a low-entropy secret.

6. **Worker outcome and output completeness remain independent.** A backend may truthfully declare success while cowork reports an output-retention fault or redaction. The caller sees both. Cowork does not rewrite the worker's verdict merely because the full answer could not be retained.

7. **`output` is paged.** The public tool accepts an optional opaque cursor and bounded page limit, and returns ordered entries, `next_cursor`, `dispatch_terminal`, `at_current_end`, redaction metadata, and output-completeness facts. A live caller may resume from its cursor as new entries arrive. A cursor is scoped to one dispatch and output format version.

8. **Ordering claims match the observation.** Cowork preserves order within each framed protocol or file descriptor and assigns a monotonic observed sequence as it reads entries. It does not claim that stdout and stderr read order proves the worker's exact cross-descriptor emission order.

9. **Binary and invalid text are not corrupted.** The output reference schema represents valid text as text and arbitrary bytes through an explicit binary encoding with byte counts. Cowork never applies lossy character replacement without marking it.

10. **Known credentials are redacted before durable retention.** Redaction follows [ADR 006](006-materialise-credentials-and-worker-environments-explicitly.md), produces typed markers, and is included in output metadata. Other workspace or task content remains sensitive user data protected by file permissions, not automatically classified or removed.

11. **Terminal completeness waits for final drain and flush.** A dispatch may be terminal while `settlement=output_pending`. `at_current_end` does not become final until the supervisor has closed the transport, drained available bytes, persisted the canonical result and output metadata, and published the final output generation or an explicit output fault.

12. **Retention cleanup is not allowed to erase unresolved evidence.** Rotation and deletion are implementation policy, but active dispatches and records with containment, persistence, control, or output faults are retained until a documented policy says they are resolved. The raw storage layout is not a public contract.

## Consequences

- Callers can inspect long-running work incrementally without requiring a public `watch` command.
- Large or binary output cannot exhaust one MCP response or be silently shortened.
- A worker can finish successfully even when retained evidence is incomplete, and the incompleteness remains prominent.
- Capturing protocol-native material consumes disk and may retain sensitive repository content.
- Consumers must page and handle typed redaction or loss markers rather than assuming one text blob.

## Confirmation

The decision is confirmed when a worker producing more than the retention budget cannot deadlock on full pipes, its later structured verdict is still parsed, `output` paginates deterministically, binary bytes round-trip through the documented encoding, stdout/stderr ordering is not overstated, and every discarded or redacted field is represented by explicit metadata.

## Provenance

Extracted from the original ADR 001 transcript and output contract, the original ADR 003 requirement to keep bulk output out of shared events, and evidence-preservation rules in original ADRs 000 and 007. The supplied v1 management surface makes this a first-class decision and the `watch` and `timeline` readers of [ADR 028](028-expose-dispatch-history-through-reader-commands.md) present what is retained here.
