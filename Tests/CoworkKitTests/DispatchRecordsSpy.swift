import CoworkKit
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
}
