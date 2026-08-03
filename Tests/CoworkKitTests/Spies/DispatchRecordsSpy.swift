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

    func write(_ record: DispatchRecord) throws {
        if refuses { throw Fault.cannotWrite }
        lock.withLock {
            written.append(record)
            asFirstWritten.append(record)
        }
    }

    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws {
        if refuses { throw Fault.cannotWrite }
        // Refuses an unknown identifier exactly as the real store does. A spy
        // that shrugs here would let a dispatcher settling the WRONG record
        // pass any test that only checks the call came back.
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            written[index] = written[index].settled(as: verdict, with: output)
        }
    }

    func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { written.first { $0.id == id } }
    }

    func start(_ id: DispatchID) throws {
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            written[index] = written[index].started()
        }
    }

}
