@testable import CoworkKit
import Foundation

/// Records what the dispatcher wrote down, in order, and can be told to fail
/// the way a full or unwritable disk would.
final class DispatchRecordsSpy: DispatchRecords, @unchecked Sendable {
    enum Fault: Error, Equatable { case cannotWrite }

    private let lock = NSLock()
    private var written: [DispatchRecord] = []
    private let refuses: Bool

    init(refuses: Bool = false) {
        self.refuses = refuses
    }

    var records: [DispatchRecord] {
        lock.withLock { written }
    }

    func write(_ record: DispatchRecord) throws {
        if refuses { throw Fault.cannotWrite }
        lock.withLock { written.append(record) }
    }

    func settle(_ id: DispatchID, as verdict: Verdict) throws {
        if refuses { throw Fault.cannotWrite }
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return }
            written[index] = written[index].settled(as: verdict)
        }
    }

    func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { written.first { $0.id == id } }
    }
}
