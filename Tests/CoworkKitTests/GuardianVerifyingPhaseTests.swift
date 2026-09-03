@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// The survey, wired into the guardian's one life: every CLI ending — killed
/// or clean — runs it between the group kill and the reap, settles what it
/// earned, and lets nothing read a provisional answer in the meantime.
///
/// The phase machine grows an explicit `verifying` state for exactly one
/// reason: `conclude` used to be synchronous end to end, and the survey puts a
/// suspension inside it. An actor is re-entrant at that suspension, so without
/// a phase entered SYNCHRONOUSLY before the first await, a concurrent
/// `terminate()` walks into the gap — toward a second reap, or toward
/// `awaitingSomebodyElsesEnding`'s fallback answer of `unchecked` for a run
/// whose real verdict is still being earned (Guardian.swift, the one
/// non-switch phase read).
///
/// Everything here drives fakes. The real-child versions of the happy paths
/// live in `GuardianRunTests`.
@Suite
struct GuardianVerifyingPhaseTests {

    /// A snapshot taken from inside a callback, carried out to the assertion.
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var held: Value?
        var value: Value? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

    private func guardian(_ control: RecordingProcessControl,
                          _ events: RecordingProcessEventSource,
                          _ discovery: RecordingProcessDiscovery,
                          bound: ExecutionBound = .unbounded) -> Guardian {
        Guardian(invocation: Invocation(executable: "/bin/bash", arguments: ["-c", "exit 0"]),
                 workspace: nil, bound: bound,
                 // Minted per guardian: a literal shared id would let one
                 // test's survey identify another test's fixtures, and this
                 // suite runs in parallel.
                 mark: DispatchID(value: "d_\(UUID().uuidString)"), channel: nil,
                 control: control, events: events, discovery: discovery)
    }

    // MARK: Every CLI ending is surveyed

    @Test func `a worker cowork stopped settles clean when the survey finds nothing`() async throws {
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        let worker = guardian(control, events, discovery)

        try await worker.start()
        events.release()                              // the child exits
        let containment = await worker.terminate(.cancelled)

        #expect(containment == .clean)
        #expect(await worker.completion?.containment == .clean)
        #expect(discovery.scans > 0, "clean was earned by a survey that actually ran")
    }

    @Test func `a worker that exits on its own account is surveyed too`() async throws {
        // The clean CLI exit funnels through the same conclude as a kill, so
        // the ordinary successful dispatch — the common case by miles — earns
        // its `clean` rather than being waved through `unchecked`.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        let worker = guardian(control, events, discovery)

        try await worker.start()
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        let run = await worker.settled()

        #expect(run.exitStatus == 0)
        #expect(await worker.completion?.containment == .clean)
        #expect(discovery.scans > 0)
    }

    @Test func `the survey runs between the group kill and the reap`() async throws {
        // The zombie window is the only safe place to look: before the SIGKILL
        // the survivors are still being made, and after the reap the group id
        // is free for a stranger to wear. The seam ledger is snapshotted from
        // inside the first scan, so the ordering is observed rather than
        // hoped.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        let atFirstScan = Box<[RecordingProcessControl.Call]>()
        discovery.onScan = { scan in
            guard scan == 1 else { return }
            atFirstScan.value = control.calls
        }
        let worker = guardian(control, events, discovery)

        try await worker.start()
        events.release()
        _ = await worker.terminate(.cancelled)

        let observed = try #require(atFirstScan.value, "no scan ever ran, so nothing was surveyed")
        #expect(observed.contains(.signalGroup(SIGKILL)),
                "the group was already killed when the survey looked")
        #expect(!observed.contains(.reap),
                "and the leader was still un-reaped, reserving the group id")
    }

    // MARK: Faults, and the one reap

    @Test func `a survey that cannot run still reaps, and settles fault`() async throws {
        // A throwing discovery must not take the reap with it: the worker is
        // still owed its one reap on every path, and the verdict is `fault` —
        // a required containment action failed — never `clean` and never a
        // hang.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        discovery.willFailToScan()
        let worker = guardian(control, events, discovery)

        try await worker.start()
        events.release()
        let containment = await worker.terminate(.cancelled)

        #expect(containment == .fault)
        #expect(control.calls.filter { $0 == .reap }.count == 1,
                "the reap survives the survey's failure — exactly once")
        #expect(!control.signalledAfterReaping)
    }

    @Test func `a second terminate during a stalled survey reads the settled answer, not a shrug`() async throws {
        // R5. The survey is a suspension inside conclude, and the actor is
        // re-entrant there. A second terminate arriving mid-survey must
        // neither reap again nor be answered with a provisional `unchecked`
        // while the real verdict is still being earned — it waits, and reads
        // what the ending settled.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        discovery.holdScans()
        let worker = guardian(control, events, discovery)

        try await worker.start()
        events.release()

        async let first = worker.terminate(.cancelled)
        try await Task.sleep(for: .milliseconds(50))   // inside the stalled survey
        async let second = worker.terminate(.shutdown)
        try await Task.sleep(for: .milliseconds(100))
        discovery.releaseScans()
        let outcomes = await (first, second)

        #expect(outcomes.0 == .clean)
        #expect(outcomes.1 == .clean,
                "the latecomer reads the verdict the survey earned, never a provisional unchecked")
        #expect(control.calls.filter { $0 == .reap }.count == 1, "exactly one path reaps")
        #expect(!control.signalledAfterReaping)
    }

    // MARK: Orthogonality, and the paths with nothing to survey

    @Test func `exit zero beside a survivor is still exit zero, and the fault sits beside it`() async throws {
        // ADR 022 clause 12. The containment answer never rewrites what the
        // worker did: a success with a leak is BOTH facts, and hiding either
        // behind the other is the collapse the clause forbids.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        let worker = guardian(control, events, discovery)

        try await worker.start()
        // The survivor carries this guardian's own mark and shrugs signals
        // off, so the survey must conclude fault. Scripted after the start,
        // because only then is the mark's id knowable — it is read back off
        // the spawn the fake recorded.
        let marked = control.spawns.first?.environment[ChildEnvironment.dispatchMark]
        let mark = try #require(marked, "the spawn carries the mark the survey searches by")
        discovery.add(pid: 950, mark: .marked(DispatchID(value: mark)), group: 951,
                      diesWhenSignalled: false)

        control.markExited(control.lastSpawned, status: 0)
        events.release()
        let run = await worker.settled()
        let final = try #require(await worker.completion)

        #expect(run.exitStatus == 0)
        #expect(final.exit == .exited(code: 0), "the worker's own outcome, untouched")
        #expect(final.containment == .fault, "and the leak said out loud beside it")
    }

    @Test func `a prevented launch stays unchecked`() async {
        // ARRIVAL-GREEN GUARD, deliberately. No worker ever existed, so no
        // survey can run and `unchecked` is the truthful answer today and
        // after the builder wires the verifier. This pin is what notices the
        // wiring overreaching into a path that has nothing to survey.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let discovery = RecordingProcessDiscovery()
        let worker = guardian(control, events, discovery)

        await worker.preventLaunch(.cancelled)
        let containment = await worker.terminate(.cancelled)

        #expect(containment == .unchecked)
        #expect(discovery.scans == 0, "there is nothing to survey where nothing was spawned")
        #expect(control.calls.isEmpty, "and nothing to signal either")
    }
}
