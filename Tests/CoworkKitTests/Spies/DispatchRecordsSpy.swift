@testable import CoworkKit
import Foundation

/// Records what the dispatcher wrote down, in order, and can be told to fail
/// the way a full or unwritable disk would.
final class DispatchRecordsSpy: DispatchRecords, @unchecked Sendable {
    enum Fault: Error, Equatable { case cannotWrite }

    private let lock = NSLock()
    private var written: [DispatchRecord] = []
    /// Every record as it was FIRST written, before any settling. Kept apart
    /// from `written` because the two answer different questions: what the
    /// store holds now, and what was put there before the worker ran.
    private var asFirstWritten: [DispatchRecord] = []
    private let refuses: Bool

    init(refuses: Bool = false) {
        self.refuses = refuses
    }

    var records: [DispatchRecord] {
        lock.withLock { written }
    }

    /// What was written down before the work began.
    var writes: [DispatchRecord] {
        lock.withLock { asFirstWritten }
    }

    /// What this spy attests. It holds records in an array and flushes nothing,
    /// so the generation is a placeholder — the subject of these tests is what
    /// the dispatcher wrote down, never whether it reached a device.
    private let held = Durability.committed(Generation(value: 0))

    @discardableResult
    func write(_ record: DispatchRecord) throws -> Durability {
        if refuses { throw Fault.cannotWrite }
        return lock.withLock {
            written.append(record)
            asFirstWritten.append(record)
            return held
        }
    }

    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict,
                with output: RetainedOutput?) throws -> Durability {
        if refuses { throw Fault.cannotWrite }
        // Refuses an unknown identifier exactly as the real store does. A spy
        // that shrugs here would let a dispatcher settling the WRONG record
        // pass any test that only checks the call came back.
        return try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            // At-most-once, as the real store is. A spy that let a second
            // ending overwrite the first would hide exactly the defect ADR 018
            // clause 5 exists to prevent — and the registry decides what an
            // ending MEANS by asking this call which one already stood.
            guard !written[index].state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: written[index].state)
            }
            written[index] = written[index].settled(as: verdict, with: output)
            return held
        }
    }

    func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { written.first { $0.id == id } }
    }

    @discardableResult
    func start(_ id: DispatchID) throws -> Durability {
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            written[index] = written[index].started()
            return held
        }
    }

    /// The launch window, kept because the registry will not authorise a launch
    /// a store cannot hold. Without it every dispatch through this spy would be
    /// refused before anything spawned, and the tests above would be measuring
    /// the spy rather than the dispatcher.
    @discardableResult
    func launching(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard !written[index].state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: written[index].state)
            }
            written[index] = written[index].launching()
            return held
        }
    }

    /// See `launching(_:owner:)`. Refused by name for a record that already
    /// ended, because a guardian registering a spawn is entitled to learn that
    /// an ending won while it was inside the syscall.
    @discardableResult
    func spawned(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            guard !written[index].state.isTerminal else {
                throw DispatchRecordRefusal.alreadyTerminal(id, state: written[index].state)
            }
            written[index] = written[index].spawned()
            return held
        }
    }

    /// The evidence that arrives after the ending. Held because `wait` is not
    /// finished with a dispatch until both are in, and a spy that dropped this
    /// would leave every waiter hanging on a record that looked final.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?) throws -> Durability {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return held }
            written[index] = written[index].settling(output ?? written[index].output,
                                                     containment: containment, sawEOF: sawEOF)
            return held
        }
    }

    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?) throws -> Durability {
        try settleEvidence(id, expecting: generation, output: output,
                           containment: containment, sawEOF: sawEOF, owner: owner,
                           usage: usage, continuationHandle: nil)
    }

    /// And the handle the capture read off stdout. Held for the reason the rest
    /// of the settlement is: this spy models a store that KEEPS settlements, and
    /// one that took the refusing default would lose the whole ending's evidence
    /// over a field — leaving every follow-up in these tests looking for a
    /// handle no settlement had written down.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?,
                        continuationHandle handle: String?) throws -> Durability {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return held }
            written[index] = written[index].settling(output ?? written[index].output,
                                                     containment: containment, sawEOF: sawEOF)
                .carrying(usage: usage)
                .carrying(continuationHandle: handle)
            return held
        }
    }

    /// AND WHAT THE WORKER REPORTED PRODUCING, for the sentence above to go on
    /// being true about this spy.
    ///
    /// It was not: the deliverables overload arrived and this spy kept taking
    /// the protocol's refusing default, which answers `notCommitted` for any
    /// non-empty list — so a settlement carrying a report was silently not a
    /// settlement here, in a spy whose whole documented purpose is to keep one.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?,
                        usage: UsageEvidence?,
                        continuationHandle handle: String?,
                        deliverables: [WorkerDeclaration.Deliverable]) throws -> Durability {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return held }
            written[index] = written[index].settling(output ?? written[index].output,
                                                     containment: containment, sawEOF: sawEOF)
                .carrying(usage: usage)
                .carrying(continuationHandle: handle)
                .carrying(deliverables: deliverables)
            return held
        }
    }

    @discardableResult
    func failSettlement(_ id: DispatchID, expecting generation: Generation,
                        because reason: String, owner: Epoch?) throws -> Durability {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return held }
            written[index] = written[index].settlementFailed()
            return held
        }
    }
}
