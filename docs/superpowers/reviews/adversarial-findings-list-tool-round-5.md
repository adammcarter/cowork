# Adversarial Findings

## Summary
No-build as specified. The start-of-traversal guarantee is internally impossible under the stated cursor: records may be removed before their page, while a restart-surviving token containing only the last identifier cannot preserve the identifier set that supposedly was enumerated once.

## Findings

### 1. The start-of-traversal guarantee is contradicted by allowed deletion
- **Severity:** High
- **Type:** race
- **Trigger / Repro:** Begin with records `d_A`, `d_B`, and `d_C`. Page 1 returns `d_A` and a cursor after it. Before page 2, another process removes `d_B`. Resume the traversal.
- **Why it breaks:** Confirmed break in the design. The contract promises that every record present when traversal started is returned, but separately says that a record removed ahead of the cursor is simply absent. Both cannot be true. Lexical ordering prevents an unchanged identifier from moving behind the cursor; it does not preserve the record long enough to return it. The append-only premise is therefore already false in the design's own removal case. If removal and recreation of the same identifier are possible, the result is worse: the traversal may return neither the start-generation nor a clearly identified replacement.
- **Suggested guard:** Choose one truthful model before building. Either create a durable traversal snapshot at page 1 and return a bounded tombstone such as `vanishedAfterSnapshot` when a captured identifier can no longer be read, or weaken the promise to a best-effort keyset traversal that is not exhaustive under concurrent deletion or insertion. Do not claim clause 9 completeness from the weaker model. Test deletion before and after the cursor, deletion of the cursor row, recreation attempts, and record-generation replacement.

### 2. The cursor cannot both enumerate once and survive restart as specified
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Page 1 enumerates and sorts the root, returns some rows, and emits the documented token containing version, root identity, and last identifier. Restart cowork, then request page 2.
- **Why it breaks:** Confirmed design contradiction. “Enumerate identifiers once” requires the later page to retain the original identifier set or an equivalent snapshot. The stated cursor carries no snapshot identifier or identifier set, and process memory is intentionally unavailable after restart. The replacement process must therefore enumerate again, which violates the one-enumeration claim and reopens mutable-set omissions. Encoding only the last identifier implements stateless keyset pagination, not a traversal captured at page 1.
- **Suggested guard:** Pick either a durable snapshot cursor or a stateless keyset cursor. A durable snapshot needs a snapshot ID, captured ordered identifiers or a durable index boundary, expiry and cleanup semantics, root binding, and bounded tombstones for vanished records. A stateless cursor may contain the last identifier, but the contract must say each page re-enumerates current names and provides no start-set guarantee. Acceptance must kill and restart the server between every pair of pages.

### 3. The task preview preserves candidate recognition, not dispatch identity
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** Create two dispatches with equal backend and workspace and tasks of equal encoded length whose first preview-sized bytes are identical but whose suffixes differ. Lose the response for one and call `list`.
- **Why it breaks:** This does not break the revised claim that `list` returns recognisable candidates, but it breaks any stronger assumption that preview plus true length uniquely recognises the task. Equal prefixes and equal byte lengths remain indistinguishable in the list row. `truncated=true` correctly reveals that recognition is incomplete, but `bytes` adds no distinguishing power in this case.
- **Suggested guard:** Keep the existing non-proof language and require the caller to inspect each candidate through `status`, which retains the exact task. Do not add a task hash casually: a stable hash can become a new correlator and may disclose equality across sensitive tasks. Add a test with same-prefix, same-length tasks and prove that the tool returns both candidates without selecting one.

### 4. A written trust invariant is insufficient unless the records root enforces it
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Configure or inherit a records root readable by another OS account, group, sandbox, service, or process acting for a different user. Connect that principal to any cowork process over the root and call `list`.
- **Why it breaks:** The policy statement resolves the semantic question—root-wide enumeration is intentional within one trust domain—but it does not make the deployment one trust domain. The security property depends on who can open the root and who can connect to a server that can open it. Without permission checks and connection provenance, a misconfigured shared root silently turns the policy assumption into cross-principal task, path, identifier, and outcome disclosure.
- **Suggested guard:** Enforce the invariant at the boundary. Create or require the root with owner-only permissions, reject symlinked or unexpectedly owned roots, refuse group/world-readable or writable roots unless an explicit insecure mode exists, and ensure the server transport cannot be reached by a different principal. Test wrong owner, mode `0755`, group-writable roots, symlink substitution, and two OS users. If enforcement is outside cowork, make it a deployment precondition checked by an acceptance harness rather than prose alone.

### 5. “Integrity-protected” requires a restart-stable secret or a different claim
- **Severity:** Medium
- **Type:** security
- **Trigger / Repro:** Modify the encoded last identifier or root identity in a cursor and resubmit it after restart.
- **Why it breaks:** A checksum or public hash can detect accidental damage but cannot provide integrity against a caller that can recompute it. A MAC needs a secret; an ephemeral secret invalidates every cursor on restart, contradicting the survival claim. A persistent secret creates durable state whose location, permissions, rotation, backup, and multi-process access are unspecified. If cursor manipulation merely changes where a caller resumes and all fields are independently validated, cryptographic integrity may be unnecessary—but then the design must stop claiming it.
- **Suggested guard:** Decide the threat model. For authenticated integrity, store one random MAC key per trust-domain root in an owner-only file, share it across cowork processes, bind the MAC to cursor version/root/snapshot or last ID, and define rotation as `cursorInvalid`. Otherwise use a canonical, strictly validated continuation token and call it validated rather than integrity-protected. Test tampering, restart, concurrent servers, key deletion, key rotation, and copying a cursor to another root.

### 6. The row is not proven bounded beyond the task field
- **Severity:** High
- **Type:** resource exhaustion
- **Trigger / Repro:** Return a row containing a very long backend identifier, a path at the platform limit, or an unreadable/undecodable tagged row whose diagnostic message embeds a large decoder error or source fragment.
- **Why it breaks:** Strong hypothesis; the supplied evidence does not contain the complete row and error schemas or their validators. The assertion that every other field is a fixed vocabulary, identifier, or path is not enough. A user-configured backend name may be unbounded unless validated. Filesystem paths are bounded by the platform but still need a known encoded maximum. The damaged-record variants are especially dangerous: if they carry raw `Error.localizedDescription`, underlying decoder context, offending bytes, or arrays of diagnostics, one error row can again exceed the page budget and recreate round 4's four-way dead end.
- **Suggested guard:** Freeze and audit the complete success and failure row schemas before implementation. Every string, array, nested diagnostic, and path representation needs a byte/count maximum or replacement by a fixed error code plus bounded detail preview and true length. Compute a demonstrable maximum encoded row size and require the page byte budget to be at least that value, or define a separately bounded oversize-row envelope. Fuzz every field and every tagged error with huge Unicode, decoder errors, long paths, and maximum backend names.

### 7. Reservation and initialisation need generation-specific traversal semantics
- **Severity:** Medium
- **Type:** race
- **Trigger / Repro:** A dispatch directory is reserved before traversal starts, appears in the sorted identifier set, but its record is installed only after the cursor has passed that lexical position.
- **Why it breaks:** The design already treats `still initialising` as a legitimate tagged row. If the initialising row itself is returned, the identifier was not hidden, but the later readable generation will not reappear in that traversal. Calling this “every record present at start” is inaccurate because only a reserved identifier, not necessarily a readable record generation, was observed. If the implementation suppresses initialising rows and waits for readable records, it can miss the dispatch entirely behind the cursor.
- **Suggested guard:** Define the guarantee in terms of identifiers and observed generations, not the vague word “record.” Return the initialising tagged row when encountered, including whatever generation/persistence facts are actually established, and state that a later generation requires `status` or a fresh traversal. Test reservation before enumeration, installation before decode, installation after cursor passage, and abandonment of a reserved directory.

## Survived
- Moving the task bound into the row fixes the mechanically fatal single-element/page-budget problem, provided every other row field and error variant is also bounded.
- A preview with true byte length and explicit truncation is sufficient for the limited purpose of presenting recognisable candidates. It is not and need not be a unique correlation token because exact task text remains available through `status`.
- The revised recovery language remains honest: `list` can support manual inspection after a lost response but cannot prove acceptance, resolve identical requests, confirm `send`, or reconstruct `follow_up` lineage.
- Lexical opaque-identifier order remains a defensible non-chronological traversal order.
- The policy “one records root is one trust domain” can discharge the semantic objection to making default and station-wide scopes coincide, but only when deployment enforcement or checked preconditions make the policy true.
- A versioned, root-bound cursor that fails by name on mismatch is the right external behaviour. Only its state and integrity mechanism remain unresolved.
- Enumerating, sorting, seeking, and decoding forward avoids quadratic rescanning within one process when the enumeration state is actually retained. It does not by itself explain restart-surviving continuation.

## Confidence & Gaps
The supplied v5 design is enough to confirm the deletion contradiction and the incompatibility between a last-identifier token, one-time enumeration, and restart survival. The evidence does not include record-deletion rules, directory reservation/install code, identifier recreation guarantees, the complete generated row schema, backend-name validation, damaged-row payloads, records-root permission checks, or cursor encoding/key storage. Those are required to decide whether recreation is impossible, whether all rows have a hard encoded maximum, and whether the one-root/one-principal invariant is enforced rather than aspirational.
