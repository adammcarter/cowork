@testable import CoworkKit
import Foundation

/// Writes the running record happily and then cannot write the ending.
///
/// Its own type rather than a flag on `DispatchRecordsSpy`, because the two
/// failures mean opposite things: a store that refuses the FIRST write leaves
/// nothing behind and nothing ran, while one that refuses the SETTLE has a
/// worker that already did the work and an ending cowork cannot record. Only
/// the second can leave a record stranded.
/// The same double under the name the registry's tests spell.
///
/// An alias rather than a second type: what those tests need is a store whose
/// ending cannot be written, which is precisely what this one is. A separate
/// class refusing the same call would be two places to keep in step for no
/// difference anybody could read off a failure.
typealias RefusingStore = SettleRefusingRecords

final class SettleRefusingRecords: DispatchRecords, @unchecked Sendable {
    enum Fault: Error, Equatable { case cannotWrite }

    private let lock = NSLock()
    private var written: [DispatchRecord] = []

    var records: [DispatchRecord] {
        lock.withLock { written }
    }

    /// What this double attests: it keeps records in an array and flushes
    /// nothing, so the generation is a placeholder no test reads.
    private let held = Durability.committed(Generation(value: 0))

    @discardableResult
    func write(_ record: DispatchRecord) throws -> Durability {
        lock.withLock {
            written.append(record)
            return held
        }
    }

    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict,
                with output: RetainedOutput?) throws -> Durability {
        throw Fault.cannotWrite
    }

    func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { written.first { $0.id == id } }
    }

    @discardableResult
    func start(_ id: DispatchID) throws -> Durability {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return held }
            written[index] = written[index].started()
            return held
        }
    }

    /// The launch window, held happily. It has to be: this double exists to
    /// stage a worker that ran and an ending nobody could write, and a store
    /// that also refused the launch would stop the dispatch long before it got
    /// anywhere near the ending.
    @discardableResult
    func launching(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        // An identifier this double never wrote is refused by name, exactly as
        // the real store refuses it. Answering happily would authorise a launch
        // for a dispatch nothing has a record of.
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            written[index] = written[index].launching()
            return held
        }
    }

    @discardableResult
    func spawned(_ id: DispatchID, owner: Epoch?) throws -> Durability {
        try lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else {
                throw DispatchRecordRefusal.noSuchRecord(id)
            }
            written[index] = written[index].spawned()
            return held
        }
    }

    /// Evidence is kept, because it is the ENDING this double cannot write.
    /// Refusing both would make a failure here ambiguous about which write was
    /// the one that did not land.
    @discardableResult
    func settleEvidence(_ id: DispatchID, expecting generation: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: SawEOF, owner: Epoch?) throws -> Durability {
        lock.withLock {
            guard let index = written.firstIndex(where: { $0.id == id }) else { return held }
            written[index] = written[index].settling(output, containment: containment,
                                                     sawEOF: sawEOF)
            return held
        }
    }
}
