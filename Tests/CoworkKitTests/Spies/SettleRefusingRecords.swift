@testable import CoworkKit
import Foundation

/// Writes the running record happily and then cannot write the ending.
///
/// Its own type rather than a flag on `DispatchRecordsSpy`, because the two
/// failures mean opposite things: a store that refuses the FIRST write leaves
/// nothing behind and nothing ran, while one that refuses the SETTLE has a
/// worker that already did the work and an ending cowork cannot record. Only
/// the second can leave a record stranded.
final class SettleRefusingRecords: DispatchRecords, @unchecked Sendable {
    enum Fault: Error, Equatable { case cannotWrite }

    private let lock = NSLock()
    private var written: [DispatchRecord] = []

    var records: [DispatchRecord] {
        lock.withLock { written }
    }

    func write(_ record: DispatchRecord) throws {
        lock.withLock { written.append(record) }
    }

    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws {
        throw Fault.cannotWrite
    }

    func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { written.first { $0.id == id } }
    }

    func start(_ id: DispatchID) throws {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return }
            written[index] = written[index].started()
        }
    }

}
