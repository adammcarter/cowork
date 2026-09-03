@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// What the NEXT cowork does with a record whose worker outlived the last one.
///
/// A detached worker's owner really is gone, so every signal the owner-loss
/// rules read is true — and their conclusion is false. No worker outcome was
/// lost: the worker is still there, or it finished and wrote its transcript and
/// its ending into the records store on its way out. Settling such a record as
/// `cancelled` would report finished work as abandoned, which is why the sweep
/// diverts instead of settling.
///
/// Diverting is not the same as claiming. What the sweep hands back is a record
/// this process has TAKEN — the owner rewritten to its own epoch, under the dead
/// owner's lease, in the same indivisible step — because on a machine running
/// several coworks over one records root, two servers starting at once must not
/// both find the same record unclaimed.
//: @use-case:dispatch.detach.a_reused_pid_is_never_taken_for_this_dispatchs_worker
@Suite
struct ALaterCoworkAdoptsAWorkerItDidNotStartTests {
    private let root: URL
    private let store: FileSystemDispatchRecords
    /// The cowork that started the work and then died. Its lease is released the
    /// moment this object goes, which is what makes it "gone" to the sweep.
    private let departed: Epoch

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("adoption-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        departed = Epoch.minted()
    }

    private let started = ProcessStartTime(seconds: 1_756_000_000, microseconds: 4321)

    /// A detached record left `running` by an owner that is no longer here — the
    /// exact residue a SIGKILLed cowork leaves behind.
    @discardableResult
    private func abandoned(pid: pid_t = 5150, deadline: Int? = nil,
                           attachment: WorkerAttachment = .detached) throws -> DispatchID {
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                       workspace: nil, attachment: attachment),
                        owner: departed)
        try store.start(id, owner: departed)
        try store.spawned(id, owner: departed)
        try store.noteWorker(id, RecordedWorker(pid: pid, started: started, group: pid),
                             deadline: deadline, owner: departed)
        return id
    }

    /// This process, arriving afterwards, with eyes a test can steer.
    private func arriving(_ discovery: any ProcessDiscovery,
                          control: any ProcessControl = RecordingProcessControl()) throws -> Ownership {
        try Ownership(root: root, epoch: Epoch.minted(), discovery: discovery, control: control)
    }

    /// A kernel in which one pid is alive, born when the record says.
    private func kernelHolding(_ pid: pid_t,
                               started when: ProcessStartTime? = nil) -> StagedDiscovery {
        StagedDiscovery(identities: [pid: ProcessIdentity(started: when ?? started,
                                                          group: pid, parent: 1)])
    }

    // MARK: The divert

    @Test func `a detached record whose worker is alive is adopted and not settled`()
        throws {
        let id = try abandoned()
        let taken = try arriving(kernelHolding(5150)).sweeping(store)

        #expect(taken.map(\.id) == [id])
        #expect(taken.first?.worker.pid == 5150)
        // NOT settled. A record cancelled here is finished work reported as
        // abandoned.
        #expect(try store.record(id)?.state == .running)
    }

    @Test func `adopting takes the record so a second cowork cannot`() throws {
        let id = try abandoned()
        let first = try arriving(kernelHolding(5150))
        #expect(try first.sweeping(store).count == 1)
        // The owner is now the adopter's, and the adopter holds that lease for
        // its whole life — so a second server arriving finds a record whose
        // owner is alive and leaves it alone. Without the rewrite both would
        // adopt one worker.
        #expect(try store.record(id)?.owner == first.epoch)
        #expect(try arriving(kernelHolding(5150)).sweeping(store).isEmpty)
    }

    @Test func `a detached record whose worker has finished is still adopted`() throws {
        // Its transcript and its ending are on the disk, so there is something
        // to settle it FROM — which is a different and better answer than owner
        // loss, and the reason "gone" is not a reason to refuse adoption.
        let id = try abandoned()
        let taken = try arriving(StagedDiscovery(identities: [:])).sweeping(store)
        #expect(taken.map(\.id) == [id])
        #expect(try store.record(id)?.state == .running)
    }

    // MARK: What is NOT adopted

    @Test func `an attached record is settled by the rules it always was`() throws {
        let id = try abandoned(attachment: .attached)
        let taken = try arriving(kernelHolding(5150)).sweeping(store)

        #expect(taken.isEmpty, "an attached worker is never adopted; its record is settled")
        let settled = try #require(try store.record(id))
        #expect(settled.state == .cancelled)
        #expect(settled.verdict?.diagnostics.contains("owner-lost") == true)
    }


    @Test func `a record whose pid now belongs to somebody else is never adopted`() throws {
        // THE REUSED-PID GUARD. The number is alive and it is a stranger: its
        // start time differs, which is the only thing that tells two users of
        // one pid apart. Adopting it would mean waiting on, signalling, and
        // publishing the output of a process that has nothing to do with this
        // dispatch.
        let id = try abandoned()
        let stranger = ProcessStartTime(seconds: started.seconds + 900,
                                        microseconds: started.microseconds)
        let taken = try arriving(kernelHolding(5150, started: stranger)).sweeping(store)

        #expect(taken.isEmpty, "a stranger wearing a freed pid was adopted as this dispatch's worker")
        // Settled as owner loss, which is the truth: the worker cannot be found.
        #expect(try store.record(id)?.state == .cancelled)
    }

    @Test func `a detached record naming no worker is settled rather than adopted`() throws {
        // Nothing may be adopted on a record that cannot say what to adopt —
        // a spawn witnessed too late to read a start time leaves exactly this.
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                       workspace: nil, attachment: .detached),
                        owner: departed)
        try store.start(id, owner: departed)
        try store.spawned(id, owner: departed)

        #expect(try arriving(kernelHolding(5150)).sweeping(store).isEmpty)
        #expect(try store.record(id)?.state == .cancelled)
    }

    @Test func `a terminal detached record is settled and not adopted`() throws {
        let id = try abandoned()
        try store.settle(id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
                         with: nil, owner: departed)
        // The run is over; what may be missing is its evidence, which is the
        // owner-loss settlement's job and not an adoption.
        #expect(try arriving(kernelHolding(5150)).sweeping(store).isEmpty)
        #expect(try store.record(id)?.state == .succeeded)
    }

    // MARK: The bound a dead process set

    @Test func `an adopted record carries the ceiling the dead process anchored`() throws {
        let id = try abandoned(deadline: 1_756_000_060)
        let taken = try arriving(kernelHolding(5150)).sweeping(store)
        #expect(taken.first?.deadline == 1_756_000_060)
        #expect(try store.record(id)?.deadline == 1_756_000_060)
    }

    @Test func `a run whose row set no ceiling is adopted with none`() throws {
        _ = try abandoned()
        #expect(try arriving(kernelHolding(5150)).sweeping(store).first?.deadline == nil)
    }
}

/// A kernel a test decides the contents of.
///
/// It exists because the one hazard adoption defends against cannot be staged
/// any other way: waiting for the kernel to recycle a pid is not a test, so the
/// stranger wearing a freed number is spoofed here instead.
struct StagedDiscovery: ProcessDiscovery {
    let identities: [pid_t: ProcessIdentity]

    func livePIDs() async throws -> [pid_t] { Array(identities.keys) }
    func identity(of pid: pid_t) -> ProcessIdentity? { identities[pid] }
    func mark(of pid: pid_t) -> MarkReading { .unmarked }
    func signalIdentified(_ pid: pid_t, _ signal: Int32) -> Int32 { 0 }
}
//: @use-case:end dispatch.detach.a_reused_pid_is_never_taken_for_this_dispatchs_worker
