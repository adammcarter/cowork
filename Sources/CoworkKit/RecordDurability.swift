/// Which write a record's bytes came from.
///
/// The store's own count of successful installs, minted by whoever wrote the
/// bytes. A claimant that could choose its own generation could name the one it
/// wished it had, and the staleness check that keeps a pre-cancel snapshot from
/// clobbering later evidence would be worth nothing.
public struct Generation: Equatable, Sendable, Codable {
    public let value: UInt64

    /// Internal for the same reason `DispatchID`'s is: a caller hands back a
    /// generation it was given, and inventing one is not something outside
    /// cowork may do.
    init(value: UInt64) {
        self.value = value
    }
}

/// What the store can honestly say about bytes it has just written.
///
/// Three answers rather than two, because installed and durable are different
/// facts. A record whose directory flush did not complete is visible to every
/// reader and still not proven to survive the power cut; collapsing that into
/// success or failure throws away the one case a caller can act on differently
/// (ADR 018 clause 17).
public enum Durability: Equatable, Sendable {
    /// On the device, and attested by a marker written after the flush.
    case committed(Generation)
    /// The bytes are installed and a reader will see them, but the flush that
    /// would prove they survive did not complete. Two different stores end up
    /// here — one whose device refused the flush, and one whose filesystem
    /// cannot make a drive promise anything at all — and neither may be dressed
    /// up as success. Carries why, because a caller deciding whether to go on is
    /// entitled to the reason rather than a flag.
    case installedButNotFlushed(Generation, because: String)
    /// Nothing was installed. What is on disk is exactly what was there before.
    case notCommitted(String)
}

//: @use-case:dispatch.observe.what_cowork_has_not_looked_at_says_so
/// Whether a worker's stream was seen to end.
///
/// Three cases, because two would lie. A record written before cowork watched
/// for EOF has no answer at all, and reading that absence as `no` would claim
/// cowork saw a stream stop short when it saw nothing.
public enum SawEOF: String, Codable, Sendable, CaseIterable {
    case yes, no, unknown
}

/// Whether cowork established that a dispatch left nothing running.
///
/// `pending` while the question is still open, and afterwards exactly what was
/// established: `clean` only when the declared discovery mechanisms — the
/// exec-time mark, the spawn ledger, and process-group membership — ran and
/// found no verified survivor (ADR 022 clauses 10 and 11); `fault` when an
/// identified process remains or a required action failed; `unchecked` on the
/// paths where no survey could run at all. `clean` is deliberately narrow: it
/// reports a search that happened and found nothing, never a proof that no
/// helper exists — a clean nobody verified is the exact untruth ADR 001
/// clause 7 forbids, which is why the case did not exist before the verifier
/// did.
public enum Containment: String, Codable, Sendable {
    case pending, unchecked, clean, fault
}

/// Whether the evidence that arrives after an ending has been written down.
///
/// Its own fact rather than something read off the verdict. A worker usually
/// says something before it is stopped, and that arrives once the ending has
/// already been committed. A settlement that failed is reported here rather
/// than left implicit, so a waiter resumes with the fault instead of hanging on
/// a record that will never settle (ADR 018 clause 17).
public enum Settlement: String, Codable, Sendable {
    case pending, complete, persistenceUncertain = "persistence_uncertain",
         persistenceFault = "persistence_fault"
}
//: @use-case:end dispatch.observe.what_cowork_has_not_looked_at_says_so

/// What a later reader can prove about a record it did not write.
///
/// Read from the marker beside the record rather than from anything inside it,
/// so the absence of proof reads as `uncertain` and never as commitment.
public enum Persistence: String, Sendable {
    case committed, uncertain
}

/// Test seam only. What the store's directory flush is allowed to do.
///
/// It is here because neither of the cases that matter can be reached any other
/// way: a directory flush only fails on a device that is failing, and the
/// filesystems that cannot promise a device are not the one the tests run on.
/// What they decide — a record every reader can see and nobody can prove is
/// durable — is the behaviour worth pinning.
public enum FlushOutcome: Sendable {
    case succeeding, failing
    /// The filesystem has no way to make the drive promise the write.
    ///
    /// Its own case rather than folded into `failing`, because the wrong answer
    /// is not a wrong outcome but a quiet one: reaching for the weaker
    /// primitive, keeping the stronger word, and telling nobody. A store that
    /// cannot promise the device has to say so.
    case unsupported
}

/// Test seam only. Which disk barrier the store just issued.
///
/// Named for what they protect, not numbered, so a test that asserts the
/// sequence is asserting the rule. Three sites, and the order is the design:
/// the staged record's bytes, then the dispatch directory that names them,
/// then the directory that names the commitment marker.
///
/// The marker's own inode was a fourth site until 2026-08-15. It protected
/// nothing: the marker is zero bytes and means what it means by its name, and a
/// name is made durable by flushing the directory holding it, which is the site
/// below. Removed as habit rather than durability.
///
/// Observes rather than controls. `FlushOutcome` already steers whether the
/// directory flush works; adding, removing, or moving a barrier is a
/// durability decision this type must not make. Production never constructs
/// an observer and never injects one.
public enum Barrier: String, Sendable, Equatable, CaseIterable {
    /// The staged record file's bytes, before the rename that makes them visible.
    case stagedRecord
    /// The dispatch directory, after the rename, so the name is on the drive too.
    case dispatchDirectory
    /// The shared `.committed/` directory that names the marker.
    case markerDirectory
}

/// Test seam only. Which disk barrier the workspace root just issued.
///
/// Its own vocabulary rather than more cases on `Barrier`, because these are a
/// different store's sites. The record store flushes one dispatch's state; this
/// flushes the two records that decide whether a directory may be created and
/// whether it may be deleted. Sharing one enum would make `allCases` a lie for
/// both.
///
/// Six, in three pairs. Every pair is the same idiom — the staged record's
/// bytes, then the root directory that names it — and each pair guards a
/// different decision:
///
/// - `provisionClaim*` takes the name exclusively, before the directory exists.
/// - `provisionIdentity*` records the device and inode a later reclaim compares
///   by, which is what keeps one dispatch's directory from being another's
///   (ADR 027 clause 2).
/// - `condemnation*` records the authorization `sweep` requires before it will
///   delete anything at all.
///
/// Observes rather than controls: adding, removing, or moving a barrier is a
/// durability decision this type must not make. Production never constructs an
/// observer and never injects one.
public enum WorkspaceBarrier: String, Sendable, Equatable, CaseIterable {
    /// The claim record's bytes, before the exclusive rename that takes the name.
    case provisionClaim
    /// The root directory, so the claimed name survives the crash.
    case provisionClaimDirectory
    /// The identity record's bytes — the device and inode reclaim compares by.
    case provisionIdentity
    /// The root directory, so the name points at the identity and not the claim.
    case provisionIdentityDirectory
    /// The condemnation record's bytes, before the workspace becomes sweepable.
    case condemnation
    /// The root directory, so the authorization to delete survives the crash.
    case condemnationDirectory
}
