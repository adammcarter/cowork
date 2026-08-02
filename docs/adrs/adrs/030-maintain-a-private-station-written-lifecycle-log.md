# ADR 030: Maintain a private station-written lifecycle log

## Status

Accepted — 2026-08-02

## Purpose

Maintain one private append-only lifecycle log, written only by the resident station, so cowork can present ordered cross-dispatch history without giving that log lifecycle authority or exposing its file representation as an interface.

## Context

The authoritative record for one dispatch answers what that dispatch currently *is*. `timeline` asks a different question: what happened across every dispatch, and in what order. Scanning dispatch directories can recover current records but cannot follow new activity cheaply, and cannot reconstruct order from wall-clock timestamps — whole-second stamps tie routinely, and sorting them has been measured placing `started` before `queued`.

The shipping implementation keeps one machine-wide append-only stream and relies on file order for exactly that reason. Its own source describes the file as a public contract that any plugin may `tail -f`, while the accepted records say the representation is private and the reader commands are the interface. Both cannot be true.

The stream has also produced two verified failures: an unreadable file rendered as an empty one, and a torn terminal line leaving a dispatch reading LIVE indefinitely.

Under the previous topology this log had several writers — the accepting server, each supervisor, and any recovering process — which forced an append lock and a rule for sealing a crashed writer's tail before another process appended onto it. [ADR 029](029-run-one-resident-cowork-station-per-user.md) removes that: the station is the only process that may append. What remains is a single-writer log, which is a materially smaller problem, but not a trivial one.

## Decision

1. **The reader commands are public; the representation is private.** `cowork watch` and `cowork timeline` are supported. The path, segment names, encoding, field names, schema version and cursor representation are implementation details. No external program may depend on them, and the source comment presenting raw tailing as a first-class client is removed. A stable machine-readable history interface would need its own record.

2. **Only the station appends.** No guardian, bridge, reader or declaration process holds an append capability or knows the log's path. This is enforced by the module graph, not by convention.

3. **A lifecycle event is a small derived index entry, not a dispatch record.** It identifies a schema version, a stable event identity, the dispatch, a per-dispatch sequence, the authoritative generation it derives from, the event kind, observation and publication times, evidence provenance, safe attribution and backend labels for filtering, and an optional bounded diagnostic. Field names and encoding stay private.

4. **The log carries nothing bulk and nothing authority-bearing.** No task text, worker output, protocol transcripts, standing instructions, role templates, tool arguments or results, credential values, continuation handles, child environments, declaration tokens, or raw workspace and evidence paths. An opaque dispatch identifier is the handle through which readers reach the authoritative record and retained evidence. Known credential bytes are redacted before any diagnostic is encoded.

5. **An event derives only from a committed record change.** The station commits the mutation durably before the event may be published. Transports, guardians, containment and retention never construct or append events; they submit observations, which [ADR 029](029-run-one-resident-cowork-station-per-user.md) routes to the state owner.

6. **The authoritative record wins every disagreement.** An event cannot create, alter or prove a lifecycle state, and authorises nothing. Where an event and the record disagree, readers present the record as current truth and mark the history stale, incomplete or inconsistent. Absence of an event never means the state change did not happen.

7. **Publication is at least once, through a durable outbox.** A committed mutation that requires an event stores a pending envelope with its identity and sequence in the record. After the record is durable the station appends and synchronises the event, then acknowledges it in a later generation. A crash between append and acknowledgement may leave a duplicate; readers suppress duplicates by event identity. There is no exactly-once delivery promise.

8. **Publication failure is independent and visible.** Failing to publish never rolls back, rewrites or reinterprets a committed state, and never terminates a worker. The record retains a pending or named event-log fault, and callers and readers surface it. If even the fault cannot be persisted, the ordinary persistence-fault rules apply.

9. **Ordering claims are narrow and named.** Within a dispatch, event sequence follows record order. Across dispatches, physical order is **publication order** — the order in which complete events were successfully appended. It is never presented as causal order. A timestamp is descriptive and never reorders tied events. A replayed pending event may appear later in physical order than its underlying transition; readers preserve that rather than reconstructing a tidier chronology.

10. **One writer, one serialised append path.** A station actor serialises encoding, append, flush and rotation. `EINTR` and positive short writes are resumed safely because no other process can interleave. No file lock exists, and none is needed: the append capability cannot be obtained outside the station.

11. **A crash tail is repaired at startup, before the log reopens for append.** A station that finds a non-newline-terminated final segment treats the trailing range as an interrupted append, seals it as one durable gap or rotates the segment, synchronises the repair, and only then accepts new events. A crash still tears a line; only interleaving as a cause has gone.

12. **Every encoded event fits within 4096 bytes including its newline.** This bounds parsing and accidental disclosure. Optional diagnostics and copied labels are omitted in a documented order with an explicit omission marker; required identity, sequence and event kind are never truncated into different values. An event whose required semantics cannot fit stays unpublished and the record carries the fault.

13. **An unreadable stream is not an empty one.** Failure to open, read or decode a segment produces a typed read fault. `watch` stays visibly degraded until it clears; `timeline` names the affected range and does not claim nothing happened there.

14. **Partial and malformed records become durable gap facts.** An unterminated trailing record is deferred while it may be an append in progress; once a stable snapshot proves it cannot complete, it becomes a gap. A newline-terminated malformed record becomes a gap immediately. Each gap has a stable identity from its segment and byte range, so it is reported once rather than on every refresh, while `history_complete=false` persists for the rest of the view. A missing or malformed terminal event never renders a terminal record as live.

15. **Rotation never truncates in place, and retention is bounded and reportable.** Rotation closes the current sequence, atomically renames, creates and synchronises a replacement, and synchronises the directory; followers track segment identity as well as offset, continue into an expected replacement, and report an unexpected shrink as a truncation gap before resetting. Retention keeps the current segment and a bounded set of complete closed segments, deletes only complete closed segments, and never touches an authoritative record or per-dispatch evidence. `timeline` reports the earliest retained point rather than implying complete history.

16. **The readers combine three sources without confusing their authority.** `watch` takes current lifecycle from records, recent worker material from per-dispatch evidence, and change order from this log. `timeline` takes retained order from this log and reconciles each dispatch's last event against its current record. Neither derives a lifecycle state from event absence, malformed history or silence.

## Consequences

- `timeline` follows one ordered history without scanning every dispatch directory.
- The per-dispatch record remains the only source of current truth.
- External scripts cannot depend on the file shape or path, which is what lets both change.
- Crash recovery may leave duplicate physical entries; readers suppress them by identity.
- Missing, unreadable, malformed and aged-out history stays visible rather than becoming an empty or confidently complete timeline.
- No lock, no lock inode, no acquisition timeout and no cross-process tail sealing — the single-writer station removes all four.
- A person keeps `watch` and `timeline`; a third-party machine-readable event API remains deliberately absent.

## Confirmation

The decision is confirmed when no process other than the station can obtain an append capability or the log path; injected `EINTR` and short writes complete within one station append; a crash after record commit but before append is recovered by the next station; a crash after append but before acknowledgement produces at most a reader-suppressed duplicate; a station killed mid-append leaves a tail that the next startup seals as a visible gap before appending; no event exceeds 4096 bytes or truncates required identity; worker output, credentials and raw paths never appear in the log; an unreadable stream renders as unreadable rather than empty; an unterminated final record is deferred and then surfaced as a persistent gap; rotation and unexpected truncation reset followers without skipping the replacement; timestamp ties retain publication order; an event disagreeing with a terminal record cannot make that dispatch appear live; and no shipped documentation or source comment presents raw tailing as supported.

## Provenance

Extracted from the append-only event contract and reader design originally carried in ADR 001, the filesystem and no-daemon decisions originally carried in ADR 003, the shipping `Events.swift` and `Timeline.swift` mechanisms, and the verified event-stream findings. Drafted first for a multi-writer topology with an append lock and cross-process tail sealing, then rewritten once [ADR 029](029-run-one-resident-cowork-station-per-user.md) made the station the only writer. Amends ADR 020 clause 1, ADR 021 clause 14 and ADR 028 clause 4.
