import Foundation

/// The one place an ending is decided.
///
/// Every claimant — a guardian reporting an exit, a cancellation, a deadline —
/// comes here, and the first one to commit is the dispatch's ending. What an
/// observation MEANS is not the observer's to say, which is what keeps an exit
/// cowork itself caused from being published as the worker's own failure
/// (ADR 018 clauses 4 and 5).
///
/// The exclusion that makes that true is the store's, not this actor's. Several
/// cowork servers run over one record root, so a decision serialised only in
/// memory would let two of them read one generation and both install an ending
/// (ADR 018 clause 15). This actor serialises the waiters and defers the ending
/// to the store's per-dispatch lock.
///
/// Nothing in this build constructs one from the production composition root.
/// It is built and raced first, and switched on afterwards.
public actor Registry {
    /// What became of a claim on a dispatch's ending.
    public enum Claim: Equatable, Sendable {
        /// The ending stood. Carries the generation it was installed at, and
        /// how much can be PROVEN about it — installed and durable are separate
        /// facts, and a caller that could not tell them apart would either
        /// refuse a visible ending or vouch for one that no flush survived
        /// (ADR 018 clause 17).
        case won(Generation, durability: Persistence)
        /// Carries the ending that stood. ONLY ever a terminal state — a
        /// non-terminal one here would contradict what "lost" means.
        case lost(terminal: DispatchState)
        /// The claim was never possible, which is a different fact from
        /// losing a race and a caller answers it differently.
        case refused(DispatchRecordRefusal)
        /// The ending did not reach the disk, so it authorises nothing. Killing
        /// a worker on the strength of this would leave a caller reading the
        /// pre-cancel state for work already dead.
        case persistenceFault(String)
    }

    private let records: any DispatchRecords
    /// The epoch every record this registry writes is answerable to. Without it
    /// a live record is unowned, and an unowned record is one no later process
    /// can tell apart from work whose owner has gone (ADR 018 clause 15).
    private let owner: Epoch

    /// Everyone waiting on a dispatch to be finished with, by dispatch and then
    /// by the ticket the waiter was given.
    ///
    /// Keyed by ticket rather than held in a list because a timeout must remove
    /// exactly its own waiter. Removing by position would expire whichever
    /// waiter happened to be first, so a caller that asked for five seconds
    /// could be released by somebody else's two hundred milliseconds.
    private var waiting: [DispatchID: [Ticket: CheckedContinuation<Void, Never>]] = [:]
    private var nextTicket: Ticket = 0

    /// One waiter's claim on its own continuation. A counter and not a UUID:
    /// it is read only inside this actor, and uniqueness within one process is
    /// the whole of what it has to promise.
    private typealias Ticket = UInt64

    public init(records: any DispatchRecords, owner: Epoch) {
        self.records = records
        self.owner = owner
    }

    /// Write a dispatch down before anything is spawned, and answer with the
    /// identifier callers will name it by.
    ///
    /// Throws rather than returning when nothing was installed. An identifier
    /// published on the strength of a write that did not happen is a dispatch
    /// the caller can ask about and cowork has no record of (ADR 016 clause 10).
    @discardableResult
    public func admit(_ record: DispatchRecord) throws -> DispatchID {
        let durability = try records.write(record, owner: owner)
        if case let .notCommitted(because) = durability {
            throw DispatchRecordFault.cannotWrite(because)
        }
        return record.id
    }

    /// Something has been handed the task: `queued` becomes `running`.
    ///
    /// The durability is returned rather than swallowed because the caller is
    /// about to act on it. A hand-over that is visible but unproven still means
    /// a worker holds the task, and that is a different decision from one that
    /// was never installed at all.
    @discardableResult
    public func handedOver(_ id: DispatchID) throws -> Durability {
        try records.start(id, owner: owner)
    }

    /// Claim this dispatch's ending, and be told whether it stood.
    ///
    /// **Nothing here may suspend.** An actor is re-entrant at every suspension
    /// point, so an `await` between reading a record and committing over it
    /// would let a second claim run in the gap, read the same non-terminal
    /// state, and win as well — two endings published for one dispatch, which
    /// is ADR 018 clause 5 failing inside the one component that exists to
    /// uphold it. So this registry does not read first at all: the store's
    /// `settle` reads, checks and installs as one step under the dispatch's
    /// lock, and every call around it is synchronous. Every line below must
    /// stay that way.
    public func claim(_ id: DispatchID, _ verdict: Verdict) -> Claim {
        do {
            switch try records.settle(id, as: verdict, with: nil, owner: owner) {
            case let .committed(generation):
                return .won(generation, durability: .committed)
            case let .installedButNotFlushed(generation, _):
                // A win, and deliberately. The record is renamed into place, so
                // every reader sees the ending and will act on it — the worker
                // must therefore die, or the visible state is a lie. What is
                // uncertain is only whether the ending survives a power cut,
                // and that travels with the answer instead of deciding it
                // (ADR 018 clause 17).
                return .won(generation, durability: .uncertain)
            case let .notCommitted(because):
                return .persistenceFault(because)
            }
        } catch let refusal as DispatchRecordRefusal {
            guard case let .alreadyTerminal(_, state) = refusal else {
                // Illegal endings and unknown records come back as refusals.
                // Reporting them as a lost race would put a NON-TERMINAL state
                // inside `lost`, which contradicts what losing means, and would
                // tell a claimant somebody beat it to an ending nobody reached.
                return .refused(refusal)
            }
            // The store refuses `alreadyTerminal` only against a record it read
            // as terminal under the lock, so this is the one refusal that can
            // honestly become `lost`.
            return .lost(terminal: state)
        } catch {
            // Anything the store could not write. It authorises nothing, so it
            // must not be dressed up as either a win or a refusal.
            return .persistenceFault("\(error)")
        }
    }

    /// Write down the evidence that arrives after the ending has been
    /// committed, and release everyone waiting on this dispatch.
    ///
    /// A failed write becomes a settlement fault rather than silence. The
    /// waiters are released either way: a fault is an answer, and holding them
    /// on a record that will never settle is not (ADR 018 clause 17).
    public func settleEvidence(_ id: DispatchID, output: RetainedOutput?,
                               containment: Containment, sawEOF: SawEOF) {
        defer { release(id) }
        do {
            guard let current = try records.record(id) else { return }
            let durability = try records.settleEvidence(
                id, expecting: current.generation, output: output,
                containment: containment, sawEOF: sawEOF, owner: owner)
            guard case let .notCommitted(because) = durability else { return }
            noteSettlementFault(id, because: because)
        } catch {
            noteSettlementFault(id, because: "\(error)")
        }
    }

    /// The worker's final evidence is not coming, and this is why.
    ///
    /// `because` reaches the store and goes no further into the record.
    /// `Settlement` has no room for a reason, and the obvious place to put one —
    /// the verdict's diagnostics — is the one place it must not go, because
    /// evidence explains an ending and never revises it (ADR 018 clause 5). A
    /// waiter learns that the evidence is not coming; why is the station log's
    /// to carry when there is one.
    public func recordSettlementFault(_ id: DispatchID, because reason: String) {
        defer { release(id) }
        noteSettlementFault(id, because: reason)
    }

    /// Wait for this dispatch to be finished with, or for `limit` to run out.
    ///
    /// Finished means SETTLED, not merely ended. A record whose ending has won
    /// but whose transcript has not arrived is incomplete while looking final,
    /// and a caller who reads `wait` as "collect the result" would be handed a
    /// cancellation with no output and containment still pending, after which
    /// the same record materially changes.
    ///
    /// The limit bounds how long this CALL blocks and never the dispatch
    /// (ADR 019 clause 7). Expiry answers with the record as it is right now —
    /// the live state, never an invented ending — and cancels nothing.
    ///
    /// `nil` means there is nothing here to wait for: no such dispatch, or a
    /// record this store cannot read.
    public func wait(_ id: DispatchID, for limit: Duration) async -> DispatchRecord? {
        guard let current = try? records.record(id) else { return nil }
        guard !isFinished(current) else { return current }

        let ticket = nextTicket
        nextTicket += 1
        // Isolated to this actor rather than detached, so the expiry lands as an
        // ordinary turn behind whatever else is in flight. A timeout running
        // concurrently with a settlement would be two claims on one waiter's
        // continuation, and resuming a continuation twice traps.
        let expiry = Task { [self] in
            try? await Task.sleep(for: limit)
            expire(ticket, of: id)
        }
        // The lost wakeup this closes: read the record, find it live, then
        // register — and a settlement landing in between is never seen, so the
        // call waits out its whole timeout on work that finished. There is no
        // `await` between the read above and this registration, and the body of
        // `withCheckedContinuation` runs on this actor before the suspension
        // takes effect, so the read and the registration are one turn and
        // nothing can settle inside it.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting[id, default: [:]][ticket] = continuation
        }
        expiry.cancel()
        // Re-read rather than carrying a record through the resume. Whoever
        // released this waiter wrote something, and the timeout wrote nothing
        // at all — only the store knows which, and only now.
        return try? records.record(id)
    }

    /// What cowork holds about this dispatch. A read and nothing more: nothing
    /// is decided on how fresh it was.
    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        try records.record(id)
    }

    // MARK: -

    /// Whether there is anything left to wait for.
    ///
    /// Both facts, not just the ending. A terminal record with a pending
    /// settlement is the case `wait` exists to keep waiting through.
    private func isFinished(_ record: DispatchRecord) -> Bool {
        record.state.isTerminal && record.settlement != .pending
    }

    /// Try to write down that the evidence is not coming.
    ///
    /// Best effort on purpose, and it never throws. This is already the path
    /// taken when a write failed, and a fault raised about a fault would only
    /// replace one silence with another — the waiters are released by the
    /// caller regardless.
    private func noteSettlementFault(_ id: DispatchID, because reason: String) {
        guard let current = try? records.record(id) else { return }
        _ = try? records.failSettlement(id, expecting: current.generation,
                                        because: reason, owner: owner)
    }

    /// Release everyone waiting on this dispatch.
    ///
    /// Each continuation is removed before it is resumed, so no waiter can be
    /// resumed twice — once by its settlement and once by the timeout that was
    /// still in flight — which traps in Swift rather than merely misbehaving.
    private func release(_ id: DispatchID) {
        guard let pending = waiting.removeValue(forKey: id) else { return }
        for continuation in pending.values { continuation.resume() }
    }

    /// One waiter's limit ran out.
    ///
    /// It removes its OWN waiter and nobody else's: the other callers waiting
    /// on this dispatch asked for their own limits, and expiring them here
    /// would end their waits on a clock they never set. Nothing about the
    /// dispatch is touched, because a caller giving up must not stop the work.
    private func expire(_ ticket: Ticket, of id: DispatchID) {
        guard let continuation = waiting[id]?.removeValue(forKey: ticket) else { return }
        if waiting[id]?.isEmpty == true { waiting[id] = nil }
        continuation.resume()
    }
}
