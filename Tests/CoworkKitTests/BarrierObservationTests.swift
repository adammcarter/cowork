@testable import CoworkKit
import Foundation
import Testing

/// What `install` actually asks of the drive, named and in order.
///
/// Every file that issues a disk barrier used to have nothing a test could
/// observe, so a mutation that dropped or reordered one stayed green. This
/// suite watches the seam; it does not steer whether a barrier runs.
@Suite
struct BarrierObservationTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("barrier-\(UUID().uuidString)")
    }

    /// The three barriers one successful `install` issues, in issue order.
    ///
    /// It was four until 2026-08-15. The zero-byte marker's own inode was
    /// flushed between the two below, and protected nothing the directory flush
    /// did not already protect: the marker means what it means by its NAME, and
    /// a name is made durable by flushing the directory holding it.
    private static let oneInstall: [Barrier] = [
        .stagedRecord, .dispatchDirectory, .markerDirectory
    ]

    private func store(observing log: IssuedBarriers) throws -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: root, observingBarriers: { log.record($0) })
    }

    // MARK: One install

    @Test func `one install issues three named barriers in order`() throws {
        let log = IssuedBarriers()
        let records = try store(observing: log)

        let durability = try records.write(
            DispatchRecord(id: DispatchID(value: "d_BARRIER"),
                           backend: "b", task: "t", workspace: nil))

        guard case .committed = durability else {
            Issue.record("an ordinary write was not committed: \(durability)")
            return
        }
        #expect(log.issued == Self.oneInstall)
    }

    // MARK: The order ADR 018 clause 17 requires

    /// The marker is written only AFTER the record and its directory have
    /// flushed — and the barrier sequence alone stopped proving that when the
    /// marker's own barrier was removed.
    ///
    /// File creation is not a barrier event, so an implementation that marked
    /// FIRST and flushed afterwards would issue the same three names in the same
    /// order and pass the test above. What still separates the two is the moment
    /// commitment becomes VISIBLE, so that is what this samples: a second reader,
    /// holding none of the writer's memory, asked at every barrier. It must not
    /// be able to say `committed` until the record and its directory are both on
    /// the device.
    ///
    /// This is a stronger reading of clause 17 than the removed barrier gave,
    /// because it observes the marker's real effect rather than a flush that
    /// happened to follow it.
    @Test func `commitment becomes visible only after the record and its directory have flushed`() throws {
        let reader = try FileSystemDispatchRecords(root: root)
        let id = DispatchID(value: "d_ORDER")
        let witness = ConcludedAtEachBarrier()
        let records = try FileSystemDispatchRecords(
            root: root,
            observingBarriers: { witness.record($0, reader.persistence(of: id)) })

        let durability = try records.write(
            DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))

        guard case .committed = durability else {
            Issue.record("an ordinary write was not committed: \(durability)")
            return
        }
        #expect(witness.seen == [
            Concluded(at: .stagedRecord, reader: .uncertain),
            Concluded(at: .dispatchDirectory, reader: .uncertain),
            Concluded(at: .markerDirectory, reader: .committed),
        ], """
        commitment must not be provable until the record and its directory have \
        both reached the device (ADR 018 clause 17), and must be provable once \
        the marker's directory has: \(witness.seen)
        """)
    }

    // MARK: A whole dispatch through the Registry

    /// Queued → launching → running → cancelled → evidence, via the real
    /// Registry API. `handedOver` is not on this path: after `authorizeLaunch`
    /// the record is already `launching`, and `start` installs nothing from
    /// there. The product walks `registerSpawn` instead.
    @Test func `a dispatch journey through the registry issues a measured barrier count`() async throws {
        let log = IssuedBarriers()
        let registry = Registry(
            records: try FileSystemDispatchRecords(root: root,
                                                   observingBarriers: { log.record($0) }),
            owner: Epoch(value: "epoch-barrier"))
        let id = DispatchID(value: "d_JOURNEY")

        try await registry.admit(
            DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        guard case let .proceed(token, _) = await registry.authorizeLaunch(id) else {
            Issue.record("a queued dispatch was not authorised to launch")
            return
        }
        _ = await registry.registerSpawn(id, token: token)
        _ = await registry.claim(id, callerCancelled)
        await registry.settleEvidence(id, output: nil, containment: .unchecked,
                                      sawEOF: .unknown)

        // 15 is the number this test measured: five installs, three named
        // barriers each. It was 20 while the marker's own inode was flushed.
        // Replace it only by measuring again.
        #expect(log.issued.count == 15)
        #expect(log.issued == Array(repeating: Self.oneInstall, count: 5).flatMap { $0 })
    }
}

/// Serialises barrier observations so the injected `@Sendable` closure cannot
/// data-race under Swift 6. Production never constructs one.
private final class IssuedBarriers: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Barrier] = []

    func record(_ barrier: Barrier) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(barrier)
    }

    var issued: [Barrier] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

/// One barrier, and what a separate reader could prove at the instant it fired.
private struct Concluded: Equatable {
    let at: Barrier
    let reader: Persistence
}

/// The same serialisation as `IssuedBarriers`, carrying the reader's verdict
/// alongside each barrier.
private final class ConcludedAtEachBarrier: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Concluded] = []

    func record(_ barrier: Barrier, _ persistence: Persistence) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Concluded(at: barrier, reader: persistence))
    }

    var seen: [Concluded] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}
