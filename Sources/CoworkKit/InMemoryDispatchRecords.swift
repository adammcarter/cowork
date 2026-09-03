import Foundation

/// Dispatch records held in memory, for as long as this process lives.
///
/// It is the whole of the at-most-once rule and none of the durability: the
/// ending it commits is committed under a lock, so many claimants still
/// produce one ending, but nothing here survives the process. A store that
/// outlives the process is S6's subject, and it must keep exactly this
/// promise.
public final class InMemoryDispatchRecords: DispatchRecords, @unchecked Sendable {
    private let lock = NSLock()
    private var byID: [String: DispatchRecord] = [:]

    public init() {}

    @discardableResult
    public func write(_ record: DispatchRecord) throws -> Durability {
        try lock.withLock {
            // Exclusive creation. Identifiers are minted rather than supplied,
            // so a collision is cowork's own failure — and writing over a
            // record would erase an ending that had already won.
            guard byID[record.id.value] == nil else {
                throw DispatchRecordRefusal.identifierAlreadyUsed(record.id)
            }
            return install(record)
        }
    }

    @discardableResult
    public func settle(_ id: DispatchID, as verdict: Verdict,
                       with output: RetainedOutput?) throws -> Durability {
        guard verdict.state.isTerminal else {
            // `running` settles nothing. Accepting it would leave the record
            // open to a later claim while looking decided.
            throw DispatchRecordRefusal.notAnEnding(verdict.state)
        }
        return try lock.withLock {
            guard let existing = byID[id.value] else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            // Read and write inside one lock: checking terminality and
            // committing the ending must be one step, or two claimants both
            // read `running` and both write.
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            // The graph, not merely "non-terminal to terminal". A dispatch
            // nothing was handed cannot have succeeded (ADR 018 clause 1).
            guard existing.state.canEnd(as: verdict.state) else {
                throw DispatchRecordRefusal.illegalEnding(id, from: existing.state,
                                                          to: verdict.state)
            }
            return install(existing.settled(as: verdict, with: output))
        }
    }

    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { byID[id.value] }
    }

    @discardableResult
    public func start(_ id: DispatchID) throws -> Durability {
        try lock.withLock {
            guard let existing = byID[id.value] else { throw DispatchRecordRefusal.noSuchRecord(id) }
            // The same guard the durable store applies, so the two stores do
            // not disagree about what a second hand-over means: the record is
            // already where this would put it, and nothing was installed.
            guard existing.state == .queued else {
                return .notCommitted(
                    "\(id.value) is already \(existing.state.rawValue); nothing was installed")
            }
            return install(existing.started())
        }
    }

    /// A launch has been authorised: `queued` becomes `launching`
    /// (ADR 018 clause 14).
    ///
    /// The same guards the durable store applies, so the two stores do not
    /// disagree about what an authorisation means. An ended record is refused
    /// by name — an ending that won must prevent the spawn outright — and any
    /// other non-queued state is a second authorisation for one dispatch.
    @discardableResult
    public func launching(_ id: DispatchID, owner: Epoch? = nil) throws -> Durability {
        try lock.withLock {
            guard let existing = byID[id.value] else { throw DispatchRecordRefusal.noSuchRecord(id) }
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            guard existing.state == .queued else {
                return .notCommitted(
                    "\(id.value) is already \(existing.state.rawValue); nothing was installed")
            }
            return install(existing.launching())
        }
    }

    /// The spawn has been registered: `launching` becomes `running`.
    ///
    /// Read and write inside one lock, for the reason `settle` is: the ending
    /// this must learn about can be committed by another claimant, and a check
    /// made outside the lock would be answered from a record that had already
    /// moved.
    @discardableResult
    public func spawned(_ id: DispatchID, owner: Epoch? = nil) throws -> Durability {
        try lock.withLock {
            guard let existing = byID[id.value] else { throw DispatchRecordRefusal.noSuchRecord(id) }
            guard !existing.state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: existing.state)
            }
            guard existing.state == .launching else {
                return .notCommitted("""
                    \(id.value) is \(existing.state.rawValue) and authorised no launch; \
                    nothing was installed
                    """)
            }
            return install(existing.spawned())
        }
    }

    /// The same fact the durable store keeps, under the same guards, so the two
    /// stores never disagree: a terminal record is left exactly as it is,
    /// because the run is over and there is no worker for anybody to find.
    @discardableResult
    public func noteWorker(_ id: DispatchID, _ worker: RecordedWorker?, deadline: Int? = nil,
                           declarationToken: String? = nil,
                           owner: Epoch? = nil) throws -> Durability {
        try lock.withLock {
            guard let existing = byID[id.value] else { throw DispatchRecordRefusal.noSuchRecord(id) }
            guard !existing.state.isTerminal else {
                return .notCommitted(
                    "\(id.value) is \(existing.state.rawValue); no worker was recorded")
            }
            return install(existing
                .observing(worker, deadline: deadline, declarationToken: declarationToken)
                .owned(by: owner ?? existing.owner))
        }
    }

    /// Write down what happened about this dispatch's teardown, without
    /// touching anything else the record says (ADR 027 clause 8).
    ///
    /// The same guards the durable store applies, so the two stores do not
    /// disagree: a terminal record is exactly what this is for, and the
    /// install goes through a transition that structurally cannot reach the
    /// verdict, containment or settlement. Ownership is not kept here, as
    /// nowhere else in this store.
    @discardableResult
    public func noteTeardown(_ id: DispatchID, _ fact: TeardownFact,
                             owner: Epoch? = nil) throws -> Durability {
        try lock.withLock {
            guard let existing = byID[id.value] else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            return install(existing.notingTeardown(fact))
        }
    }

    /// Hold the record at its next generation, and say it is committed.
    ///
    /// `committed` rather than an uncertainty, because this store's promise is
    /// the process's lifetime and it has kept the whole of it — the write is as
    /// complete here as it will ever be. Reporting uncertainty instead would
    /// make every caller refuse a dispatch over a durability this store never
    /// offered.
    ///
    /// Called with the lock already held.
    private func install(_ record: DispatchRecord) -> Durability {
        let generation = Generation(value: record.generation.value + 1)
        byID[record.id.value] = record.installed(as: generation)
        return .committed(generation)
    }
}
