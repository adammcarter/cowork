@testable import Cowork
import CoworkKit
import CoworkWire
import Foundation
import Testing

/// `Ground.adopt` puts the work it takes on where the drain can see it.
///
/// **Attachments alone cannot pin this.** A suite that builds an `Attachments`
/// and attaches a registry by hand proves the counter works and says nothing
/// about whether the adoption path ever calls it — measured, the mutant that
/// removed the attach passed every such test and the daemon journey too. The
/// only thing that catches it is driving the real `Ground` and asking the drain
/// afterwards.
@Suite
struct GroundAttachesAdoptedWorkToTheDrainTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ground-adopt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func ground() throws -> Ground {
        try Ground(configurationPath: root.appendingPathComponent("config.toml").path,
                   recordsPath: root.appendingPathComponent("dispatches").path)
    }

    /// A worker that outlives this test, and a record left `running` under a
    /// DEAD owner — exactly the residue a SIGKILLed cowork leaves behind.
    ///
    /// The record is written under an epoch whose lease is released before this
    /// returns, so the ground's own `reconcile` finds it unclaimed and mints the
    /// `Adoptable` itself. Nothing here fabricates one: its initialiser is
    /// internal on purpose, because a record only becomes adoptable by passing
    /// the reused-pid guard, and a test that minted its own would be asserting
    /// on a value the sweep would never have produced.
    private func abandonedWorker(under ground: Ground) throws -> pid_t {
        // A REAL process, because the observer polls the kernel for liveness and
        // a made-up pid would be read as a worker that had already ended — which
        // settles immediately and never reaches the watch this test is about.
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sh")
        sleeper.arguments = ["-c", "sleep 30"]
        try sleeper.run()
        let pid = sleeper.processIdentifier
        let started = try #require(RealProcessDiscovery().identity(of: pid)?.started)

        // A DEPARTED owner: its lease is taken and released inside this scope,
        // so by the time the ground sweeps, the records look like a dead
        // process's.
        // Spelled with the `d_` prefix the store mints, because the epoch lease
        // lives in `.epochs` beside the dispatch directories and the prefix is
        // what keeps the two namespaces from colliding.
        let id = DispatchID(value: "d_\(UUID().uuidString)")
        let departed = Epoch.minted()
        do {
            let owner = try Ownership(root: URL(fileURLWithPath: ground.recordsPath),
                                      epoch: departed)
            try ground.records.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                                    workspace: nil, attachment: .detached),
                                     owner: owner.epoch)
            try ground.records.start(id, owner: owner.epoch)
            try ground.records.spawned(id, owner: owner.epoch)
            try ground.records.noteWorker(
                id, RecordedWorker(pid: pid, started: started, group: pid),
                deadline: nil, declarationToken: nil, owner: owner.epoch)
        }
        return pid
    }

    @Test func `a worker this daemon adopted is counted by the drain`() async throws {
        let ground = try ground()
        let worker = try abandonedWorker(under: ground)
        defer { kill(worker, SIGKILL) }

        // THE REAL SWEEP mints what is adopted, so this drives the whole path a
        // daemon takes rather than a value the test invented.
        let adoptable = try ground.reconcile()
        #expect(adoptable.count == 1, "the sweep did not take the abandoned detached record")

        let attachments = Attachments()
        await ground.adopt(adoptable, attachedTo: attachments)
        await attachments.retire(because: "a newer cowork is installed")

        // NO WAIT. The slot is taken on `adopt`'s own turn, before it returns,
        // precisely so there is no interval in which an adopted worker is
        // running and the drain reads zero — this assertion is what pins that,
        // and it passed with a bounded wait in front of it while the slot was
        // still being taken inside the watch task.
        #expect(await attachments.liveDispatches() >= 1, """
            the worker this daemon adopted is invisible to the drain, so a retiring daemon \
            would exit out from under work that had just survived one death
            """)
        #expect(await attachments.mayLeave() == false)
    }

    @Test func `a direct stdio cowork adopts without a drain to attach to`() async throws {
        // The other caller, which passes no attachments at all: it has no drain,
        // holds the worker for as long as it lives, and must not trap on the
        // absent one.
        let ground = try ground()
        let worker = try abandonedWorker(under: ground)
        defer { kill(worker, SIGKILL) }
        await ground.adopt(try ground.reconcile())
    }
}
