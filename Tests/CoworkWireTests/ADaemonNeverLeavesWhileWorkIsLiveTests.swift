import CoworkKit
import Darwin
import Foundation
import Testing

@testable import CoworkWire

/// THE UPGRADE RULE, and the one invariant in the daemon worth the name.
///
/// Installing a new cowork does not swap code under running work. A shim whose
/// build differs from the daemon's asks it to retire; a retiring daemon stops
/// taking sessions and goes ONLY when nothing is live. If somebody's worker runs
/// for an hour, the new build waits an hour. That is the accepted cost, chosen
/// over the alternative — killing work because a binary arrived.
///
/// "Live" means exactly the set `Registry.shutdown` would end, which is what
/// makes "no dispatch is live" the same sentence as "nothing dies if this
/// process exits now".
///
/// The ROW for this rule is proved by `ANewBuildWaitsForRunningWorkJourney`,
/// against a real daemon with a real worker. These cases are the rule itself,
/// where a mutation can be aimed at it directly — and where removing the
/// live-dispatch check turns three of the five red.
@Suite struct ADaemonNeverLeavesWhileWorkIsLiveTests {
    /// A daemon nobody has asked to retire never leaves, however idle it is.
    /// Sessions attach to it for days.
    @Test func anIdleDaemonNobodyRetiredStays() async throws {
        let attachments = Attachments()
        #expect(await attachments.mayLeave() == false)
        await attachments.attach(try registry())
        #expect(await attachments.mayLeave() == false)
    }

    /// Retired with nothing running: it goes, and the build the user installed
    /// serves the next session.
    @Test func aRetiredDaemonWithNothingLiveGoes() async throws {
        let attachments = Attachments()
        await attachments.attach(try registry())
        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.mayLeave())
    }

    /// **THE ONE THAT MATTERS.** Retired WITH a dispatch live: it stays, and it
    /// stays for as long as that dispatch does.
    @Test func aRetiredDaemonWithAWorkerRunningStays() async throws {
        let attachments = Attachments()
        let live = try registry()
        await attachments.attach(live)
        let running = try await admitOne(to: live)

        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.liveDispatches() == 1)
        #expect(await attachments.mayLeave() == false,
                "a daemon left while somebody's worker was still running — installing a binary killed live work")

        // That it goes once the work IS over is the release path, and it is
        // proved separately below rather than by settling a worker that never
        // existed: a slot is given up on the ending AND its evidence, which is
        // a whole worker lifecycle rather than a fact this test can assert.
    }

    /// One session's work holds the daemon for every other session too. There is
    /// one process, so there is one answer.
    @Test func workOnAnySessionHoldsTheWholeDaemon() async throws {
        let attachments = Attachments()
        let quiet = try registry()
        let busy = try registry()
        await attachments.attach(quiet)
        await attachments.attach(busy)
        _ = try await admitOne(to: busy)
        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.mayLeave() == false)
    }

    /// A session that hangs up takes its work off the count with it, which is
    /// what lets a drain ever finish.
    @Test func aSessionThatLeavesStopsHoldingTheDaemon() async throws {
        let attachments = Attachments()
        let going = try registry()
        await attachments.attach(going)
        _ = try await admitOne(to: going)
        await attachments.retire(because: "a newer cowork is installed")
        #expect(await attachments.mayLeave() == false)
        await going.shutdown()
        await attachments.detach(going)
        #expect(await attachments.mayLeave())
    }

    // MARK: The stage

    /// Every root this suite makes, removed when it is done with them. A test
    /// that leaves a records root behind leaves one per case per run, and the
    /// next run then meets a directory it did not make.
    private static let litter = Litter(prefix: "cw-drain-")

    private func registry() throws -> Registry {
        let root = URL(fileURLWithPath: "/tmp/cw-drain-\(getpid())-\(Self.litter.next())")
        Self.litter.keep(root)
        let records = try FileSystemDispatchRecords(root: root)
        return Registry(records: records, owner: .minted(), outputRoot: root,
                        sealedCeiling: 1 << 20, sealedAge: 3600)
    }

    /// One dispatch, LIVE — admitted and authorised, which is the state a
    /// dispatch is in from the moment a worker may exist for it. The slot is
    /// what `shutdown` would end and what a drain therefore has to wait for, so
    /// a test that stopped at `admit` would be asking a weaker question than
    /// the rule.
    private func admitOne(to registry: Registry) async throws -> DispatchID {
        let id = try await registry.admit(DispatchRecord(
            id: DispatchID(value: "d_\(UUID().uuidString.prefix(8))"),
            backend: "slow", task: "run for a while",
            workspace: nil, intent: "Hold the daemon"))
        _ = await registry.authorizeLaunch(id)
        return id
    }
}

/// The roots one suite made, and the ones earlier runs left behind.
///
/// **Swept on the way IN, not only on the way out.** A suite's own store is a
/// `static let` and a `static let` is never deallocated, so a deinit here runs
/// on no run that matters — and the roots then accumulate one per case per run
/// until a truncated name collides with one and a test fails on a permission.
/// Every root carries the pid that made it, so a root whose process is gone is
/// litter this run may remove and one whose process is alive is another run's.
final class Litter: @unchecked Sendable {
    private let lock = NSLock()
    private var made = 0
    private var roots: [URL] = []

    init(prefix: String) {
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: "/tmp")) ?? []
        where name.hasPrefix(prefix) {
            let owner = name.dropFirst(prefix.count).prefix { $0.isNumber }
            guard let pid = pid_t(owner), kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? files.removeItem(atPath: "/tmp/" + name)
        }
    }

    func next() -> Int {
        lock.lock()
        defer { made += 1; lock.unlock() }
        return made
    }

    func keep(_ root: URL) {
        lock.lock()
        roots.append(root)
        lock.unlock()
    }

    deinit { for root in roots { try? FileManager.default.removeItem(at: root) } }
}

