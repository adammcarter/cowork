@testable import CoworkKit
import Foundation
import Testing

/// What provisioning and reclamation actually ask of the drive, named and in
/// order.
///
/// `WorkspaceProvisioning` issued barriers no test could see, so a mutation
/// that dropped or moved one stayed green — the same hole `BarrierObservation`
/// closed for the record store. This suite watches the seam; it does not steer
/// whether a barrier runs.
@Suite
struct WorkspaceBarrierObservationTests {
    private static let canary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    private struct Fixture {
        let stage: URL
        let root: URL

        init() throws {
            #expect(!FileManager.default.fileExists(
                atPath: WorkspaceBarrierObservationTests.canary.path),
                "the deletion canary must be absent before a reclamation test runs")
            stage = FileManager.default.temporaryDirectory
                .appendingPathComponent("workspace-barrier-\(UUID().uuidString)")
            root = stage.appendingPathComponent("root")
            try FileManager.default.createDirectory(at: stage,
                                                    withIntermediateDirectories: false)
        }

        func remove() {
            #expect(!FileManager.default.fileExists(
                atPath: WorkspaceBarrierObservationTests.canary.path),
                "reclamation deleted outside the root it was given")
            try? FileManager.default.removeItem(at: stage)
        }
    }

    /// The four barriers one successful `provision` issues, in issue order.
    ///
    /// Two records, each installed the same way: the staged bytes, then the
    /// directory that names them. The claim is taken before the directory
    /// exists; the identity is written once the directory has been created and
    /// identified.
    private static let oneProvision: [WorkspaceBarrier] = [
        .provisionClaim, .provisionClaimDirectory,
        .provisionIdentity, .provisionIdentityDirectory,
    ]

    /// The two a successful `reclaim` issues: the condemnation record that
    /// authorizes a deletion, and the directory that names it.
    private static let oneReclaim: [WorkspaceBarrier] = [
        .condemnation, .condemnationDirectory,
    ]

    // MARK: One provision

    @Test func `one provision issues four named barriers in order`() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let log = IssuedWorkspaceBarriers()
        let root = try WorkspaceRoot(at: fixture.root,
                                     observingBarriers: { log.record($0) })

        _ = try root.provision(for: DispatchID(value: "d_PROVISION_BARRIER"))

        #expect(log.issued == Self.oneProvision)
    }

    // MARK: One reclaim

    @Test func `one reclaim issues two named barriers in order`() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let log = IssuedWorkspaceBarriers()
        let root = try WorkspaceRoot(at: fixture.root,
                                     observingBarriers: { log.record($0) })
        let workspace = try root.provision(for: DispatchID(value: "d_RECLAIM_BARRIER"))
        log.forget()

        #expect(root.reclaim(workspace) == .removed)
        #expect(log.issued == Self.oneReclaim)
    }

    // MARK: The whole provisioned-workspace path

    /// Provision then reclaim, which is every barrier a provisioned workspace
    /// costs from creation to deletion.
    ///
    /// Six is the number this test measured. Replace it only by measuring
    /// again — and if a barrier is ever removed, this count moves in the same
    /// commit as the removal.
    @Test func `a provisioned workspace costs six barriers from creation to deletion`() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let log = IssuedWorkspaceBarriers()
        let root = try WorkspaceRoot(at: fixture.root,
                                     observingBarriers: { log.record($0) })

        let workspace = try root.provision(for: DispatchID(value: "d_JOURNEY_BARRIER"))
        #expect(root.reclaim(workspace) == .removed)

        #expect(log.issued.count == 6)
        #expect(log.issued == Self.oneProvision + Self.oneReclaim)
    }

    /// A sweep with nothing condemned asks the drive for nothing.
    ///
    /// Barriers are paid per record written, not per sweep, so an idle
    /// housekeeping pass must not touch the device at all.
    @Test func `a sweep with nothing to reclaim issues no barriers`() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let log = IssuedWorkspaceBarriers()
        let root = try WorkspaceRoot(at: fixture.root,
                                     observingBarriers: { log.record($0) })
        _ = try root.provision(for: DispatchID(value: "d_IDLE_SWEEP"))
        log.forget()

        #expect(root.sweep().isEmpty)
        #expect(log.issued.isEmpty)
    }

    // MARK: The order the protocol depends on

    /// The barrier names and their order do not, on their own, prove the rule
    /// the barriers exist for.
    ///
    /// Directory creation and the two renames are not barrier events, so an
    /// implementation that created the workspace BEFORE claiming its name, or
    /// moved it into the sweepable namespace BEFORE its condemnation reached
    /// the device, would issue the same six names in the same order and pass
    /// every test above. What separates them is the state on disk at the
    /// instant each barrier fires, so that is what this samples — the same
    /// filesystem a crash would leave behind, read at six points:
    ///
    /// - the claim is on the device before the directory it names exists, so a
    ///   crash can leave a claim without a workspace but never a workspace
    ///   without its claim;
    /// - the identity is written only once there is a real directory to take it
    ///   from (ADR 027 clause 2 — one dispatch's directory is its own, and the
    ///   device and inode are what later prove it);
    /// - the condemnation reaches the device while the workspace is still in
    ///   quarantine, so nothing is ever sweepable before the authorization to
    ///   sweep it is durable.
    @Test func `what a crash would find at each barrier`() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = DispatchID(value: "d_ORDER_BARRIER")
        let onDisk = OnDiskAtEachBarrier(root: fixture.root, workspace: id.value)
        let root = try WorkspaceRoot(at: fixture.root,
                                     observingBarriers: { onDisk.record($0) })

        let workspace = try root.provision(for: id)
        #expect(root.reclaim(workspace) == .removed)

        #expect(onDisk.seen == [
            Visible(at: .provisionClaim, workspace: false, quarantined: 0, reclaimable: 0),
            Visible(at: .provisionClaimDirectory, workspace: false, quarantined: 0, reclaimable: 0),
            Visible(at: .provisionIdentity, workspace: true, quarantined: 0, reclaimable: 0),
            Visible(at: .provisionIdentityDirectory, workspace: true, quarantined: 0, reclaimable: 0),
            Visible(at: .condemnation, workspace: false, quarantined: 1, reclaimable: 0),
            Visible(at: .condemnationDirectory, workspace: false, quarantined: 1, reclaimable: 0),
        ], """
        a claim must be durable before the directory it names exists, an \
        identity must be taken from a directory that already exists, and a \
        workspace must not become sweepable before its condemnation has \
        reached the device: \(onDisk.seen)
        """)
    }
}

/// Serialises barrier observations so the injected `@Sendable` closure cannot
/// data-race under Swift 6. Production never constructs one.
private final class IssuedWorkspaceBarriers: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [WorkspaceBarrier] = []

    func record(_ barrier: WorkspaceBarrier) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(barrier)
    }

    /// Drops what has been seen so far, so a test can measure one operation of
    /// a sequence without arithmetic standing in for a measurement.
    func forget() {
        lock.lock()
        defer { lock.unlock() }
        recorded.removeAll()
    }

    var issued: [WorkspaceBarrier] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

/// One barrier, and the state a crash at that instant would leave on disk.
private struct Visible: Equatable {
    let at: WorkspaceBarrier
    let workspace: Bool
    let quarantined: Int
    let reclaimable: Int
}

/// Samples the real filesystem at every barrier, from outside the writer.
///
/// It reads only directories a reader can name — the root, its quarantine and
/// its reclaiming namespace — and never the writer's own memory. It also never
/// calls back into `WorkspaceRoot`: the observer fires with that object's
/// operation lock held, and a reader that took it would deadlock rather than
/// report.
private final class OnDiskAtEachBarrier: @unchecked Sendable {
    private let root: URL
    private let workspace: String
    private let lock = NSLock()
    private var recorded: [Visible] = []

    init(root: URL, workspace: String) {
        self.root = root
        self.workspace = workspace
    }

    func record(_ barrier: WorkspaceBarrier) {
        let seen = Visible(
            at: barrier,
            workspace: FileManager.default.fileExists(
                atPath: root.appendingPathComponent(workspace).path),
            quarantined: Self.count(in: root.appendingPathComponent("quarantine")),
            reclaimable: Self.count(in: root.appendingPathComponent("reclaiming")))
        lock.lock()
        defer { lock.unlock() }
        recorded.append(seen)
    }

    var seen: [Visible] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private static func count(in directory: URL) -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.count ?? -1
    }
}
