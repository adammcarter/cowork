# Adversarial Findings

## Summary
NO-BUILD. v3 makes the right epistemic sacrifice for best-effort diagnostic bytes, but it still permits later bytes to become externally visible before the preceding loss is durably established, so a frozen snapshot can look continuous and remain permanently false; the same global drop-first priority is unsafe for any stream that supplies evidence for the worker verdict.

## Findings

### 1. Later bytes can overtake an unresolved loss and create a permanently false snapshot
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Fill the persistence queue. Let stdout observation interval `100..<200` be discarded and recorded only in volatile bounded memory. Then let interval `200..<300` persist successfully and receive `publication_sequence = 41` while the emergency loss publication is delayed or failing. Call `follow` or freeze a `tail` snapshot at ceiling 41, then crash before the loss fact commits.
- **Why it breaks:** v3 separates observation position from publication order, but it does not state a continuity barrier between them. A loss interval has no publication sequence until its fact commits, while later retained bytes can still commit and become visible. The response at ceiling 41 therefore contains bytes after a missing interval with no durable fact saying that the interval is missing. Publishing the loss later at sequence 42 does not repair the already-frozen snapshot; crashing first makes the false snapshot permanent. `capture_gap_unknown` at recovery is too late for data already returned. This follows directly from the chosen overflow policy and the two-identity model (`2026-08-06-output-retention-design(3).md`, lines 279–309).
- **Suggested guard:** Add a per-source durable continuity barrier. Once any observed interval is unresolved, no later segment from that source may become externally publishable until a durable exact gap or a durable `continuity_unknown_from` marker precedes it. If the emergency path cannot commit that marker, cowork may continue draining and discarding, but it must stop publishing subsequent bytes from that source and settle indeterminate. Red-test a delayed loss-fact commit, a later successful segment commit, a frozen cursor, and a crash.

### 2. “Keep draining first” is wrong for streams that establish the verdict
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Use a backend whose stdout carries a validated terminal declaration, declared result, `needs_input`, `blocked`, or another protocol frame required to establish the dispatch outcome. Saturate the queue so that frame is discarded under the global keep-draining policy, then let the process exit zero.
- **Why it breaks:** Preserving the worker's execution is not the highest-order invariant when the discarded bytes are the only evidence cowork uses to decide what happened. In that case cowork has preserved an execution it can no longer truthfully classify. A known or unknown gap does not automatically invalidate the kernel fact “process exited zero,” but it does invalidate any higher-level `succeeded` claim whose proof depends on the missing channel or on the absence of a declaration. v3 already recognises protocol frames and declared results as semantic records, so treating all captured bytes as equally discardable is internally inconsistent. The attached ADR 020 and backend contracts were not supplied, so the exact affected terminal states cannot be confirmed; the missing evidence-dependency rule is nevertheless a design blocker.
- **Suggested guard:** Split the control/evidence plane from best-effort retained output. Parse and durably settle outcome-bearing frames before they enter the discardable retention queue, or give that plane an explicit policy of bounded backpressure followed by containment. Define a per-backend outcome-evidence table: which facts come from exit status, which from authenticated frames, and which outcomes become indeterminate when a gap can intersect their proof. Name `process_outcome` separately from `dispatch_outcome` if both are exposed.

### 3. The discard policy is still unspecified at the exact edge that determines correctness
- **Severity:** High
- **Type:** other
- **Trigger / Repro:** Configure a queue with one slot. Put stdout segment A in persistence, then receive fatal stderr segment B and another stdout segment C while A is still in flight. Apply the v3 statement “discard by a deterministic, stated policy.”
- **Why it breaks:** No actual policy is stated. Drop-newest can discard B and defeat the diagnostic-tail goal. Drop-oldest may target A after writing has begun, requiring cancellation and cleanup of a partially durable object. Refusing to evict in-flight work reduces the usable queue below its configured bound. Per-source reserves and borrowing add further choices about which source pays when capacity is reclaimed. Different reasonable implementations produce different retained bytes, different gap facts, and different worker-blocking behaviour; a red-test author cannot derive one correct result from this design (`2026-08-06-output-retention-design(3).md`, lines 284–295 and 345–348).
- **Suggested guard:** Specify the complete admission algorithm: incoming-versus-oldest eviction, whether in-flight items are ever revocable, source reserve and borrowing order, stderr/capture-fact priority, the unit of eviction, and what happens when only protected or in-flight items remain. Include deterministic examples for queue capacities 0, 1, and N and simultaneous stdout/stderr arrivals.

### 4. A fencing epoch cannot transfer live capture authority over an anonymous pipe
- **Severity:** High
- **Type:** race
- **Trigger / Repro:** Process A owns the worker and the stdout/stderr read descriptors under capture epoch 7. Attempt to move capture ownership to process B under epoch 8 before descriptor closure. Consider both cases: A is merely fenced but still alive, and A is genuinely dead.
- **Why it breaks:** If A is alive, fencing its durable publications does not fence the destructive act of reading: A can still consume bytes from the pipe and then fail its epoch check, losing those bytes before B sees them. If A is dead, B cannot reconstruct A's process-local anonymous pipe descriptors merely by acquiring a durable lease; capture cannot resume from the durable record. Thus an independently transferable live-capture lease has no safe hand-off point. The existing ownership implementation was not supplied, so this is a strong hypothesis rather than a confirmed code break, but the design does not state the required physical hand-off mechanism (`2026-08-06-output-retention-design(3).md`, lines 329–331).
- **Suggested guard:** Make live drain authority inseparable from the dispatch owner that holds the descriptors. A subordinate capture epoch may fence post-EOF publication, recovery, compaction, and purge only after all descriptors are closed and callbacks are quiescent. If the live owner dies before that boundary, recovery must settle an unknown suffix; it must not claim to resume capture. Add process-level tests for stale owner, owner death, terminal-but-still-draining, and post-EOF recovery.

### 5. Any owner crash can create an unknown gap; storage failure is not required
- **Severity:** High
- **Type:** data loss
- **Trigger / Repro:** With healthy storage, let the drain path read bytes and assign their observation interval. Kill cowork after the read returns but before either the segment or a loss fact is durably committed.
- **Why it breaks:** The read has irreversibly removed the bytes from the kernel pipe, while both the queue item and the observation watermark are still volatile. Recovery cannot know whether zero bytes or many bytes were consumed after the last durable point. v3 frames `capture_gap_unknown` as the result of storage failure plus crash, but a normal `SIGKILL`, power loss, or process crash at this point is sufficient (`2026-08-06-output-retention-design(3).md`, lines 279–295 and 303–305).
- **Suggested guard:** Durably mark the capture epoch “open/dirty” before the first read and clear it only in the same durable settlement that seals the final per-source watermark. On recovery from any unclean owner loss, settle `indeterminate(owner_lost, unknown_after: last_durable_observation_position)` for each affected source, regardless of storage health. Fault-inject a crash after read, after enqueue, during write, after rename, and before metadata settlement.

### 6. Exact loss accounting still has unbounded fragmentation
- **Severity:** High
- **Type:** resource exhaustion
- **Trigger / Repro:** Make persistence oscillate so that one fixed-size segment commits, the next is discarded, the next commits, and so on for more intervals than the configured fact budget. Each lost interval is separated by retained bytes and therefore cannot be exactly coalesced with its neighbours.
- **Why it breaks:** A bounded number of exact intervals cannot represent an adversarially unbounded alternating retained/lost pattern. Keeping every interval violates the memory and metadata bounds. Merging them into one exact interval falsely labels retained bytes as lost. Dropping old intervals silently loses accounting. The separately capped fact budget states the limit but not the truthful degradation when the limit is reached (`2026-08-06-output-retention-design(3).md`, lines 284–295 and 345–348).
- **Suggested guard:** Define a monotonic degradation rule. For example, once exact-gap capacity is exhausted, durably replace all later detail with `continuity_unknown_from = X` and stop externally publishing later bytes from that source; or deliberately evict the retained islands necessary to make one exact gap. Never relabel a superset as an exact loss. Test more than the maximum interval count with alternating success and failure.

### 7. Commit order can reverse a source’s authenticated byte order
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Read source segment A at observation range `0..<64`, then B at `64..<128`. Stall A's file write or `fsync`, allow B to finish first, and assign B the earlier publication sequence because sequence is allocated at commit.
- **Why it breaks:** v3 correctly refuses a merged chronology across descriptors, but byte order within one descriptor is authenticated by the drain path and is required to reconstruct the stream. If commit order is allowed to differ from observation order, tail pagination can call A “later” than B, and a derived text or line view can concatenate the source backwards. A split UTF-8 scalar or protocol frame across A/B makes the corruption concrete. “One serialized publication point” does not itself force per-source FIFO completion (`2026-08-06-output-retention-design(3).md`, lines 303–309).
- **Suggested guard:** Require a per-source publication barrier: later observation ranges may finish writing out of order, but cannot receive externally visible publication order until every earlier retained or lost range is durably resolved. Alternatively, make every derived source view page by observation position rather than publication sequence. Red-test delayed A, fast B, a scalar split across the boundary, and mixed-source concurrent commits.

### 8. Per-dispatch capture leases do not enforce a system-wide quota
- **Severity:** High
- **Type:** race
- **Trigger / Repro:** Run two cowork processes owning different dispatches. Under a 100 MB global quota with 70 MB apparently free, let each process concurrently reserve and commit 60 MB after independently reading the same global usage value.
- **Why it breaks:** Both per-dispatch epoch checks can succeed while aggregate storage reaches 120 MB, violating the quota and possibly the free-space and emergency-fact reserves. The same race exists between writers, compaction, recovery of orphan files, and purge. v3 states a system-wide quota but adds only a dispatch-level capture lease; it does not identify a root-wide atomic reservation or durable accounting authority.
- **Suggested guard:** Add a cross-process root quota ledger with atomic reserve/commit/release operations, fencing, and crash-reclaimable reservations. Charge temporary files, metadata, preallocated emergency space, orphan recovery, and compaction peak space before admitting work. Prove it with two real OS processes and crash one after reservation but before commit.

### 9. “Purge atomicity covers metadata and files together” is not an implementable protocol
- **Severity:** High
- **Type:** data loss
- **Trigger / Repro:** Purge a capture-sealed dispatch and crash at either boundary: after deleting or renaming a segment but before committing metadata, or after metadata declares the bytes deleted but before the file removal is durable.
- **Why it breaks:** Ordinary filesystem operations do not provide one atomic transaction spanning the record and multiple segment files. The first crash leaves metadata referencing a missing file; the second can leave sensitive bytes consuming disk after quota accounting says they are gone. The write-side protocol is concrete, but the purge side is only an assertion (`2026-08-06-output-retention-design(3).md`, lines 332–340).
- **Suggested guard:** Specify a recoverable purge transaction. A viable shape is a durable purge intent/tombstone, atomic rename of the whole output generation to a tombstoned directory where possible, parent-directory `fsync`, metadata transition, then idempotent physical deletion and reservation release. Readers must recognise every intermediate state. Fault-inject every step and verify both confidentiality and quota accounting after restart.

### 10. `indeterminate` conflates final unknowability with a recoverable ownerless state
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Lose the capture owner after worker termination while renamed segments or metadata recovery remain possible. Let `capture-settled` observe `indeterminate(reason: ownership_lost)`, then allow a new owner to validate the files and discover that capture was actually complete.
- **Why it breaks:** If `indeterminate` is a settled terminal state, later changing it to `complete` makes “settled” non-monotonic. If it is not terminal, `capture-settled` must not return it. Leaving the record `pending` while ownerless creates the opposite problem: a wait can remain pending forever unless recovery is guaranteed. The four values therefore mix activity, ownership, and epistemic result; a recoverable `orphaned/recovering` condition is the hidden fifth state (`2026-08-06-output-retention-design(3).md`, lines 311–325).
- **Suggested guard:** Separate at least three axes: capture activity (`open | sealing | recovering | sealed`), ownership (`owned | orphaned`), and final accounting result (`complete | known_incomplete | unknown`). Keep the final result monotonic. At decode, reject: any sealed state with open descriptors, pending callbacks, volatile queue items, or unresolved publication barriers; `complete` with any known/unknown observation gap; final `unknown` followed by later publication; and terminal-worker plus indefinitely pending capture after its settlement deadline. Do not reject `complete` with a nonterminal worker solely on that cross-product: it can be legal if every capture descriptor irrevocably closed early. Define separately whether nonterminal plus sealed-incomplete is legal and how continuing writes avoid blocking or altering the worker.

### 11. Storage decoupling does not guarantee fair draining across descriptors
- **Severity:** High
- **Type:** race
- **Trigger / Repro:** Put stdout and stderr on one serial drain executor. Have stdout produce continuously while its callback reads until `EAGAIN`; simultaneously write enough stderr to fill its kernel pipe.
- **Why it breaks:** A hot stdout source can monopolise the drain executor or be immediately re-enqueued, delaying stderr service until the worker blocks on stderr. The bounded persistence queue and per-source storage reserves do not address scheduling fairness before the queue. Cowork has then violated its top priority—keep draining—even though persistence is completely decoupled.
- **Suggested guard:** Specify nonblocking descriptors, a bounded read quantum per callback, round-robin or independently scheduled service, and a maximum service-latency invariant per active descriptor. Stress-test continuous stdout plus a fatal stderr burst and assert that neither writer blocks because the other source monopolised draining.

### 12. The file-creation trust boundary remains explicitly unclosed
- **Severity:** Medium
- **Type:** security
- **Trigger / Repro:** Between validation of `~/.cowork/dispatches/<id>/output/` and creation or rename of a temporary segment, replace a path component or target name with a symlink. Then let capture write or rename the segment.
- **Why it breaks:** v3 retains the earlier statement that the root trust argument does not prove the creation path is symlink-safe. A path-based check followed by `open`, `rename`, or recovery cleanup can be redirected outside the gated root, potentially overwriting another same-user file or publishing attacker-chosen content. No implementation was supplied, so exploitability against the actual APIs is unconfirmed; the design still lacks the guard it says it needs (`2026-08-06-output-retention-design(3).md`, lines 213–247).
- **Suggested guard:** Anchor all operations to verified directory file descriptors and use component-by-component `openat`/equivalent operations with no-follow, exclusive creation, type/owner/link-count checks, and relative rename/unlink calls. Never re-resolve an absolute path after the root gate. Test symlinks at the dispatch directory, output directory, temp name, final name, and recovery/purge paths.

## Survived

- Cutting public turn attribution was correct on the supplied evidence. A declaration that a turn is complete does not establish which earlier bytes belong to that turn unless the backend contract also authenticates framing and ordering on the same stream. No such contract was supplied, so neither turn filtering nor `cowork_turn_observed` is justified (`2026-08-06-output-retention-design(3).md`, lines 354–362).
- Fixed-size raw segments with explicitly meaningless boundaries survive the split-read, binary, split-UTF-8, and evicted-prefix attacks. The required boundary flags prevent a retained suffix from being mislabeled as a complete line (`2026-08-06-output-retention-design(3).md`, lines 341–344).
- Separating worker outcome from capture settlement is the right model. A terminal worker with pending capture is usable provided `list`, both waits, recovery, and the settlement deadline obey the state invariants above; process exit alone must not seal output (`2026-08-06-output-retention-design(3).md`, lines 311–325).
- Per-source observation coordinates plus a distinct publication coordinate correctly avoid pretending stdout and stderr share an observed chronology. The remaining failure is the missing continuity and FIFO rule, not the existence of two identities (`2026-08-06-output-retention-design(3).md`, lines 298–309).
- The write-side durability order—safe temp creation, file sync, rename, parent-directory sync, then synced metadata—survives the basic crash-window attack for publication. Purge requires its own transaction rather than weakening that result (`2026-08-06-output-retention-design(3).md`, lines 329–340).
- Replacing “immutable” with “capture-sealed” is accurate. Administrative deletion can coexist with a final capture result as long as retention availability and deletion gaps remain separately visible.

## Confidence & Gaps

The supplied evidence is a design document, not implementation. Findings 1, 3, 5–11 are confirmed design omissions or contradictions because the required ordering, state, and quota rules are absent. Finding 2 depends on which backend protocol bytes are outcome-bearing, and finding 4 depends on the exact existing dispatch ownership and descriptor-lifetime implementation; confirming their concrete blast radius requires ADR 020, the backend protocol contracts, and the ownership/capture code. The `list`, `wait`, cursor encoding, queue algorithm, purge implementation, and root-gating APIs were also not supplied, so no claim is made that an unseen implementation already contains guards absent from this design.
