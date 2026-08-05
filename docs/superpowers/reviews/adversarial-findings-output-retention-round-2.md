# Adversarial Findings

## Summary
**NO-BUILD.** v2 fixes the conceptual errors in v1, but its new bounded capture queue creates an impossible contract: when persistence cannot keep up, cowork cannot simultaneously keep draining, remain memory-bounded, preserve every byte, and durably account for every loss. The most dangerous concrete break is that queue overflow occurs before publication sequence assignment, so the design cannot identify or durably report the ranges it promises were lost.

## Findings

### 1. The bounded queue contract is internally impossible
- **Severity:** Critical
- **Type:** invariant violation
- **Trigger / Repro:** Configure a bounded capture queue of capacity Q, run a worker that continuously writes faster than persistence can commit, then stall or fail the output filesystem long enough to fill Q.
- **Why it breaks:** The design requires all four of these at once: never block the worker, keep the queue strictly bounded, never silently drop, and durably report loss. Once Q is full, there are only three physical choices: stop reading and eventually block the worker; keep reading into unbounded memory; or discard bytes. Discarding can be honest only if the loss fact itself can be durably committed, but the same persistence path is stalled or failed. An in-memory loss counter is not durable and disappears on crash. v2 says there is a “stated overload policy” but does not state one, and no policy can satisfy the current promises without weakening at least one of them. This is a confirmed design contradiction, not an implementation detail. The conflict is in the queue contract and capture-fault claims at design lines 134–144.
- **Suggested guard:** Choose and state a priority order. The credible contract is: keep draining; discard according to a deterministic policy when the queue is full; maintain bounded in-memory loss accounting; attempt to durably publish that accounting through an independently reserved emergency path; and admit that a storage failure plus process crash can leave an **unquantified capture gap**. Add red tests for sustained overload, total filesystem failure, crash during overflow, and recovery that reports `capture_gap_unknown` rather than fabricated exact ranges. If exact durable accounting is non-negotiable, cowork must be allowed to backpressure or terminate/contain the worker.

### 2. Overflowed bytes have no identity, so promised loss ranges cannot exist
- **Severity:** Critical
- **Type:** invariant violation
- **Trigger / Repro:** Fill the bounded queue, then receive another pipe read that must be discarded before any segment from that read reaches the serialized publication point.
- **Why it breaks:** v2 assigns sequence numbers only at successful serialized publication, but also promises queue-overflow and capture-fault facts with affected “sequence and byte ranges.” Bytes rejected before publication have no publication sequence. Assigning a sequence later creates holes whose ordering against concurrently committed data is unknowable; assigning it at read time violates the new rule that sequence is assigned only at publication. This is a direct contradiction between lines 103–108 and 134–144. Per-descriptor byte offsets could identify observed bytes, but the design has not defined them as a durable pre-publication identity or explained how they survive a crash.
- **Suggested guard:** Separate identities. Assign a monotonic **observation position per source descriptor** synchronously in the drain path, before enqueue/drop, and use that coordinate for captured/lost byte intervals. Assign the global publication sequence only when a segment or loss fact commits. Test concurrent stdout/stderr reads, queue rejection, partial enqueue, crash before loss publication, and recovery without inventing a global order for uncommitted observations.

### 3. `output_complete` is a boolean over at least three materially different states
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Compare: (a) a terminal worker whose callbacks are still draining normally, (b) a descendant that holds a descriptor until the capture deadline expires, and (c) a permanent disk fault that prevents final publication. All can surface as terminal plus `output_complete=false`.
- **Why it breaks:** Callers cannot tell “still settling; wait may succeed” from “settled incomplete; no more bytes will ever arrive” or “finalisation ownership was lost and status is uncertain.” `list` cannot present actionable status, and `wait` cannot know whether to return, continue waiting, or fail. A boolean moves the ambiguity rather than resolving it. The design itself recognizes a permanent `capture_incomplete` outcome at lines 97–99, but does not give it a state distinct from pending completion.
- **Suggested guard:** Replace the boolean with a durable capture settlement state, for example `pending`, `complete`, `incomplete(reason, final_watermark_or_gap)`, and `indeterminate(reason)`. Define two waits explicitly: worker-terminal wait and capture-settled wait, with separate deadlines. `list` must expose both worker outcome and capture settlement. Test every cross-product that is legal, and reject impossible combinations at decode/recovery.

### 4. No cross-process capture owner prevents double finalisation, purge, or recovery races
- **Severity:** Critical
- **Type:** race
- **Trigger / Repro:** Process A supervises a worker and has live callbacks or queued segments. After the worker becomes terminal but before capture settles, process B opens the same records root and performs startup recovery, quota reclamation, purge, or capture finalisation for that dispatch.
- **Why it breaks:** v2 defines a serialized publication point inside one capture path but does not define who exclusively owns that point across cowork processes. A durable record alone does not stop B from concluding that A is dead, deleting unpublished temp files, advancing settlement, or purging retained segments while A is still active. Conversely, if both may publish, they can allocate the same next sequence or commit conflicting ceilings. The user explicitly asks whether a second cowork process can read the root; the design does not specify read-only coexistence versus mutation ownership. This is a strong confirmed gap because cross-process behavior is part of the requested composition, while no lease, epoch, fencing token, or compare-and-swap rule appears in v2.
- **Suggested guard:** Introduce a process-lifetime or per-dispatch capture lease with a durable epoch/fencing token. Every segment publication, final settlement, recovery mutation, and purge must prove the current epoch. Readers may coexist but cannot mutate. Recovery may acquire ownership only after proving the old owner is gone. Test two real OS processes racing publication/finalisation, stale-owner writes after takeover, and purge during active ownership.

### 5. The rename protocol is not durable without directory settlement
- **Severity:** Critical
- **Type:** data loss
- **Trigger / Repro:** Write and `fsync` a temp segment, atomically rename it to its final name, publish the record reference, then crash or lose power before the containing directory entry is durably synced.
- **Why it breaks:** `fsync` of the file makes file contents durable; it does not necessarily make the rename’s directory entry durable. After recovery, the record may durably reference a final segment name that is absent, or the temp/final name state may differ from what publication assumed. v2 lists temp metadata, file `fsync`, atomic rename, then record publication at lines 101–112, but does not require `fsync` of the output directory after rename and before publishing the reference. This defeats the stated “ceiling only after committed or durably recorded as loss” invariant.
- **Suggested guard:** Define the full ordering: create temp safely, write, `fsync(temp)`, rename, `fsync(parent directory)`, then atomically commit and durably sync record metadata. Recovery must validate referenced segments and classify missing files as corruption/indeterminate loss, never silently lower the ceiling. Fault-inject every boundary, including directory-sync failure.

### 6. Purge and quota eviction invalidate “immutable” terminal output and frozen snapshots
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Open a tail snapshot on a terminal dispatch, obtain a cursor with snapshot ceiling N, then let age/count policy or global quota purge some or all referenced segments before the next page.
- **Why it breaks:** “Output becomes immutable” is incompatible with administrative deletion and quota reclamation unless immutable means only “never appended or rewritten,” not “remains readable.” Binding a cursor to a ceiling does not pin the underlying data. The next page may see deletion, a changed floor, or no dispatch at all. v2 says cursors freeze snapshots at lines 114–132 and separately requires purge semantics at lines 170–182, but does not define their interaction. Reporting a deletion gap is honest, but then snapshots are explicitly non-repeatable and terminal output is not immutable in the ordinary caller-visible sense.
- **Suggested guard:** Narrow the claim to **capture-sealed**, not immutable. Define whether snapshots acquire retention leases. Either pin segments for a bounded lease and charge the lease against quota, or state that every page may return an administrative-deletion gap even for a terminal dispatch. Define purge atomicity for metadata plus files and cursor behavior after full dispatch deletion. Test purge between every pair of pages and during a read.

### 7. Derived line and text views cannot start truthfully at an evicted floor without boundary state
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Emit a UTF-8 scalar or one logical line across segments S1 and S2; evict S1 while retaining S2; request the text or line-derived view beginning at S2.
- **Why it breaks:** A decoder that carries state across segment boundaries works only while the preceding bytes remain available or a decoder checkpoint is retained. After head eviction, S2 may begin with UTF-8 continuation bytes, or in the middle of a line. The view cannot honestly emit a complete line, decide whether a replacement character is caused by invalid input versus missing prefix, or reconstruct parser framing that began before `retained_floor`. The design acknowledges streaming state and truncation at lines 73–80 but does not define restart state at an eviction boundary. The storage boundary stopped lying; the derived view now risks doing so.
- **Suggested guard:** Every derived item must carry explicit boundary truth: `prefix_missing`, `suffix_missing`, `decode_started_without_prior_state`, and source byte intervals. Never label a retained suffix as a complete line. Either store bounded decoder/parser checkpoints at safe boundaries or begin each retained window in an explicitly unknown state until a validated resynchronization point. Test multibyte scalars, CRLF split across eviction, no-newline megabyte lines, invalid UTF-8, parser frames spanning the floor, and page boundaries inside all of them.

### 8. Publication sequence is not observation order, but the API shape invites that inference
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** Read stdout bytes first, delay their disk write, then read and quickly persist stderr bytes. The serialized publication point assigns stderr the earlier global sequence.
- **Why it breaks:** Sequence assignment at publication closes gaps, but it orders persistence completion, not pipe observation. A caller following the global sequence can infer that stderr was observed first even though the opposite occurred. Cross-descriptor order was already known to be unprovable; v2 avoids claiming descriptor order in prose but still exposes one global sequence and absolute ranges without naming its semantics. This is not a problem if sequence is explicitly only a publication cursor, but it becomes a wrong-result bug if any UI, derived line stream, or caller treats it as output chronology.
- **Suggested guard:** Name it `publication_sequence` and state that it establishes only stable pagination order. Preserve per-descriptor observation positions separately. Do not offer a merged chronological stream unless a backend provides an authenticated ordering envelope. Test delayed persistence and reverse callback completion across descriptors.

### 9. The stderr reserve can cause starvation, stranded capacity, and diagnostic misclassification
- **Severity:** Medium
- **Type:** resource exhaustion
- **Trigger / Repro:** (a) A stdout-only worker reaches the global cap while an unused stderr reserve remains; (b) a worker floods stderr with non-diagnostic noise; (c) cowork capture facts grow until their protected reserve competes with payload needed to explain the failure.
- **Why it breaks:** Descriptor identity does not establish semantic importance. A static stderr partition can strand capacity while evicting useful stdout, and a malicious or merely noisy worker can consume the “diagnostic” reserve with junk. If reserves are borrowable, reclamation can evict previously retained bytes unexpectedly and needs deterministic gap accounting. If capture-fact metadata shares the same finite pool, a loss storm can recursively consume the space needed to describe loss. v2 acknowledges explicit allocation at lines 146–155 but leaves the edge policy open.
- **Suggested guard:** Specify reserves as bounded minimum protected tails, not semantic trust. Define borrowing, reclaim order, minimum forward progress per active source, and a separately capped/coalesced fact budget. A single worker must not monopolize the system-wide reserve. Test stdout-only, stderr-only, alternating floods, many concurrent dispatches, and recursive overflow-fact generation.

### 10. Read-time redaction can leak across page, segment, and eviction boundaries
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Emit a redactable literal split across two segments or two pages; request pages separately, or evict the first segment before rendering the second.
- **Why it breaks:** Pinning a redaction version into the cursor prevents policy drift but does not establish that the redactor has enough adjacent raw context to recognize a token spanning boundaries. A page-local redactor can reveal both halves; a streaming redactor needs bounded look-behind/look-ahead and must delay output until a match is decidable. Eviction may remove required prefix context. The design suppresses raw coordinates and discusses version pinning at lines 192–207, but does not define where redaction occurs or its cross-boundary state. This is a strong hypothesis because the actual redaction algorithm and maximum pattern width are absent.
- **Suggested guard:** Define redaction as a stream transform over a frozen raw snapshot with an explicit maximum context requirement, overlap windows, and no release of undecidable suffix bytes until the next chunk or final boundary. When required context was evicted, return an unavailable/redaction-indeterminate fact rather than plaintext. Red-test every secret split point across capture segments, pages, truncation floors, and final EOF.

### 11. `cowork_turn_observed` remains a misleading public field with no demonstrated decision value
- **Severity:** Medium
- **Type:** other
- **Trigger / Repro:** During turn 1, buffer worker output; send the turn-2 reply; flush the buffered bytes; then display or consume `cowork_turn_observed=2`.
- **Why it breaks:** The field is technically true but predictably interpreted as causal attribution, especially because its only obvious purpose is to associate output with a conversation turn. Documentation does not survive aggregation, UI labels, analytics, or downstream code. The design itself demonstrates that read time is contaminated by buffering, scheduling, descriptor callbacks, and persistence pressure at lines 40–60. A weak fact that cannot safely drive filtering, grouping, ordering, or diagnosis has not earned its public schema cost. The reasoning about the sealed turn declaration is correct: a completion declaration proves that a turn ended, not which prior or subsequent raw bytes belong to it. It would qualify only if the backend protocol bound byte ranges or authenticated frames to a turn identity.
- **Suggested guard:** Cut `cowork_turn_observed` from the public output schema. Keep it, at most, in opt-in internal diagnostics named as a local state sample with timestamp and no turn-oriented query surface. Add a schema test ensuring no public filter, grouping, or “turn output” label can be built from it.

## Survived
- Cutting turn filtering was correct. The sealed `cowork-session-v1` completion declaration does not authenticate byte membership, so it cannot restore per-turn output attribution.
- Fixed-size binary segments with explicitly meaningless boundaries survive the storage-level boundary attack. They are a sound physical unit provided derived views expose missing-prefix/suffix state.
- Separating `source_descriptor` from semantic `kind` survives. The refusal to classify unparsed bytes as protocol frames is consistent with the system’s honesty rule.
- Tail snapshots with a frozen committed ceiling and follow cursors with an absolute committed scan position survive append races in principle. Empty filtered pages advancing their scan position is the right anti-stall rule.
- Base64 plus explicit content encoding survives arbitrary-byte and split-UTF-8 attacks at the raw transport layer.
- The records-root placement argument survives. Keeping protected output under the gated `~/.cowork` root is stronger than writing it into caller-supplied workspaces, though the creation path still requires descriptor-relative, no-follow filesystem operations.
- Excluding content search remains correct. The explicit admission that redaction is not a defence against an actively exfiltrating worker prevents the design from making an impossible confidentiality claim.

## Confidence & Gaps
The verdict is based on the v2 design, not implementation. No queue algorithm, record schema, cursor encoding, purge transaction, redactor, filesystem code, multi-process ownership protocol, or `list`/`wait` contract was supplied. Code and red tests are required to determine whether existing infrastructure already provides a fenced single writer, directory `fsync`, symlink-safe descriptor-relative creation, atomic record replacement, and durable ownership recovery. The most useful next evidence would be the lifecycle record state machine, current cross-process ownership rules, the exact output configuration schema, and the proposed overload/purge algorithms.
