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

    /// The four barriers one successful `install` issues, in issue order.
    private static let oneInstall: [Barrier] = [
        .stagedRecord, .dispatchDirectory, .marker, .markerDirectory
    ]

    private func store(observing log: IssuedBarriers) throws -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: root, observingBarriers: { log.record($0) })
    }

    // MARK: One install

    @Test func `one install issues four named barriers in order`() throws {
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

        // 20 is the number this test measured: five installs, four named
        // barriers each. Replace it only by measuring again.
        #expect(log.issued.count == 20)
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
