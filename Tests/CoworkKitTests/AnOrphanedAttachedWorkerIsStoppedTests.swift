//: @use-case:dispatch.detach.an_attached_worker_that_outlives_its_owner_is_stopped
@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// An attached worker that did NOT die with its parent.
///
/// **Measured 2026-09-03.** Three cursor workers spawned by a cowork replaced at
/// 22:39 were still running at 22:54, reparented to launchd and committing to
/// their branches, while their records said `cancelled` and `dispatch_list
/// running` returned nothing. The belief that an attached worker dies with its
/// parent is only true of a worker that WRITES: it dies of SIGPIPE at its next
/// write, and one that is quiet for an hour lives an hour. So the sweep stops
/// what the record names, and the record's word `cancelled` becomes true rather
/// than a hope.
///
/// Its own file rather than a section of the adoption suite, because a use-case
/// binding is a span and two rows cannot nest in one file.
@Suite
struct AnOrphanedAttachedWorkerIsStoppedTests {
    private let root: URL
    private let store: FileSystemDispatchRecords
    private let departed: Epoch

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("orphan-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        departed = Epoch.minted()
    }

    private let started = ProcessStartTime(seconds: 1_756_000_000, microseconds: 4321)

    @discardableResult
    private func abandoned(pid: pid_t = 5150) throws -> DispatchID {
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                       workspace: nil, attachment: .attached),
                        owner: departed)
        try store.start(id, owner: departed)
        try store.spawned(id, owner: departed)
        try store.noteWorker(id, RecordedWorker(pid: pid, started: started, group: pid),
                             deadline: nil, owner: departed)
        return id
    }

    private func arriving(_ discovery: any ProcessDiscovery,
                          control: any ProcessControl) throws -> Ownership {
        try Ownership(root: root, epoch: Epoch.minted(), discovery: discovery, control: control)
    }

    private func kernelHolding(_ pid: pid_t,
                               started when: ProcessStartTime? = nil) -> StagedDiscovery {
        StagedDiscovery(identities: [pid: ProcessIdentity(started: when ?? started,
                                                          group: pid, parent: 1)])
    }

    @Test func `an attached worker still running under a dead owner is stopped`() throws {
        let control = RecordingProcessControl()
        let id = try abandoned(pid: 5150)

        _ = try arriving(kernelHolding(5150), control: control).sweeping(store)

        #expect(control.calls.contains(.signalGroup(SIGTERM)), """
            the record was settled `cancelled` and the worker it names was left running — the \
            one state "running" exists to make impossible, and the worker outlives every cowork \
            that will ever start: \(control.calls)
            """)
        #expect(try store.record(id)?.state == .cancelled)
    }

    /// The reused-pid guard, on this path as on adoption. A number whose start
    /// time no longer matches belongs to a stranger, and a stranger is not
    /// signalled on the strength of a number that used to be ours.
    @Test func `an attached record whose pid now belongs to a stranger signals nobody`() throws {
        let control = RecordingProcessControl()
        let stranger = ProcessStartTime(seconds: 1_756_000_999, microseconds: 1)
        try abandoned(pid: 5150)

        _ = try arriving(kernelHolding(5150, started: stranger), control: control).sweeping(store)

        #expect(!control.calls.contains(.signalGroup(SIGTERM)), """
            a process that merely wears this dispatch's old pid was signalled: \(control.calls)
            """)
    }

    /// A worker that is already gone leaves no identity, and there is nothing
    /// to stop. The record is settled and no signal is sent to an empty number.
    @Test func `an attached record whose worker is already gone signals nobody`() throws {
        let control = RecordingProcessControl()
        try abandoned(pid: 5150)

        _ = try arriving(StagedDiscovery(identities: [:]), control: control).sweeping(store)

        #expect(!control.calls.contains(.signalGroup(SIGTERM)), "\(control.calls)")
    }
}
//: @use-case:end dispatch.detach.an_attached_worker_that_outlives_its_owner_is_stopped
