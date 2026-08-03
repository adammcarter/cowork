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

    public func write(_ record: DispatchRecord) throws {
        try lock.withLock {
            // Exclusive creation. Identifiers are minted rather than supplied,
            // so a collision is cowork's own failure — and writing over a
            // record would erase an ending that had already won.
            guard byID[record.id.value] == nil else {
                throw DispatchRecordRefusal.identifierAlreadyUsed(record.id)
            }
            byID[record.id.value] = record
        }
    }

    public func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws {
        guard verdict.state.isTerminal else {
            // `running` settles nothing. Accepting it would leave the record
            // open to a later claim while looking decided.
            throw DispatchRecordRefusal.notAnEnding(verdict.state)
        }
        try lock.withLock {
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
            byID[id.value] = existing.settled(as: verdict, with: output)
        }
    }

    public func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { byID[id.value] }
    }

    public func start(_ id: DispatchID) throws {
        try lock.withLock {
            guard let existing = byID[id.value] else { throw DispatchRecordRefusal.noSuchRecord(id) }
            byID[id.value] = existing.started()
        }
    }

}
