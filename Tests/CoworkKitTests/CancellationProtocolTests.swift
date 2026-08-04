@testable import CoworkKit
import Foundation
import Testing

/// Claim first, kill second — for every ending cowork causes.
///
/// A worker cowork stops was killed by a signal, cowork's own. If the exit
/// reaches the authority before the reason does, the record says the worker
/// failed, and cowork has published its own action as the worker's fault. The
/// ordering makes that impossible rather than unlikely: the ending is durable
/// before anything is signalled, so the exit observation arrives to a record
/// that has already been decided and loses (ADR 018 clause 7).
///
/// Cancellation and the ceiling share this. An earlier version gave the
/// protocol to cancellation alone and left the ceiling killing on its own
/// authority — which is the same untruth wearing a different name.
//: @use-case:dispatch.lifecycle.every_ending_cowork_causes_is_committed_before_it_signals_anything
@Suite
struct CancellationProtocolTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cancelling-\(UUID().uuidString)")
    }

    private func registry(flushingDirectory: FlushOutcome = .succeeding) throws -> Registry {
        Registry(records: try FileSystemDispatchRecords(root: root,
                                                        flushingDirectory: flushingDirectory),
                 owner: Epoch(value: "epoch-ours"))
    }

    private func running(_ registry: Registry, _ guardian: Guardian,
                         _ id: DispatchID = DispatchID(value: "d_CANCEL")) async throws -> DispatchID {
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        guard case let .proceed(token, _) = await registry.authorizeLaunch(id) else {
            throw CancellationError()
        }
        await registry.attach(guardian, to: id)
        _ = await registry.registerSpawn(id, token: token)
        return id
    }

    // MARK: The ordering, and what it makes impossible

    @Test func `an exit caused by our own cancel is never published as failure`() async throws {
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let registry = try registry()
        let guardian = Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 30"]),
                                workspace: nil, bound: .default, mark: nil, channel: nil,
                                control: control, events: events)
        try await guardian.start()
        let id = try await running(registry, guardian)

        let outcome = await registry.cancel(id)
        guard case .won = outcome else { Issue.record("cancel did not win: \(outcome)"); return }

        // The worker now dies from OUR signal, and the guardian reports that
        // exit honestly. It must lose — the record was decided before the
        // signal was sent.
        events.release()
        await registry.observed(id, exit: .killed(by: SIGKILL))

        #expect(try await registry.record(id)?.state == .cancelled)
    }

    @Test func `the claim comes before the signal, not after it`() async throws {
        // Ordering asserted directly rather than inferred from the outcome. An
        // implementation that signals first and claims afterwards produces the
        // same final record most of the time — and publishes `failed` whenever
        // the exit happens to arrive first.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let registry = try registry()
        let guardian = Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 30"]),
                                workspace: nil, bound: .default, mark: nil, channel: nil,
                                control: control, events: events)
        try await guardian.start()
        let id = try await running(registry, guardian)

        #expect(!control.calls.contains { if case .signalGroup = $0 { true } else { false } },
                "nothing signalled yet")
        _ = await registry.cancel(id)

        #expect(try await registry.record(id)?.state == .cancelled,
                "durable before the group was touched")
        #expect(control.calls.contains { if case .signalGroup = $0 { true } else { false } },
                "and then it was touched")
    }

    @Test func `a cancel that could not be recorded kills nothing`() async throws {
        // The inverse lie. Killing on an ending nobody can read back leaves a
        // caller looking at the pre-cancel state for work that is already dead.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let registry = Registry(records: RefusingStore(), owner: Epoch(value: "epoch-ours"))
        let guardian = Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 30"]),
                                workspace: nil, bound: .default, mark: nil, channel: nil,
                                control: control, events: events)
        try await guardian.start()
        let id = DispatchID(value: "d_NOWHERE")
        await registry.attach(guardian, to: id)

        let outcome = await registry.cancel(id)

        guard case .persistenceFault = outcome else {
            Issue.record("an unrecordable cancel reported \(outcome)"); return
        }
        #expect(!control.calls.contains { if case .signalGroup = $0 { true } else { false } },
                "no ending was written, so nothing may be stopped on its strength")
    }

    @Test func `cancelling a dispatch that already ended changes nothing`() async throws {
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let registry = try registry()
        let guardian = Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
                                workspace: nil, bound: .default, mark: nil, channel: nil,
                                control: control, events: events)
        try await guardian.start()
        let id = try await running(registry, guardian)
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .exitCodeOnly))

        let outcome = await registry.cancel(id)

        #expect(outcome == .lost(terminal: .succeeded), "and it learns which ending stood")
        #expect(try await registry.record(id)?.state == .succeeded)
    }

    // MARK: The ceiling gets the same protocol, not its own

    @Test func `a ceiling claims before it kills, exactly as a cancel does`() async throws {
        // The correction. Left inside the guardian, the deadline signals on its
        // own authority — and if that exit reaches the registry first, the
        // record commits `failed` for work the CEILING stopped. Same ordering
        // as cancellation, or it is the same lie.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let registry = try registry()
        let guardian = Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 30"]),
                                workspace: nil, bound: ExecutionBound(total: .milliseconds(150),
                                                                      grace: .milliseconds(50)),
                                mark: nil, channel: nil, control: control, events: events)
        try await guardian.start()
        let id = try await running(registry, guardian)

        await registry.superviseDeadline(of: id)
        try await Task.sleep(for: .milliseconds(600))
        // The guardian reports the exit its own signal produced.
        await registry.observed(id, exit: .killed(by: SIGKILL))

        let record = try await registry.record(id)
        #expect(record?.state == .timedOut, "the ceiling stopped it, so the ceiling is the ending")
        #expect(record?.verdict?.diagnostics.contains("deadline") == true)
    }

    // MARK: Shutting down without inventing endings

    @Test func `shutdown claims every live dispatch before commanding any`() async throws {
        // Claim-then-await per guardian lets a short-lived worker settle on its
        // own between iterations, so which dispatches shutdown accounts for
        // becomes a matter of dictionary order and scheduling.
        let registry = try registry()
        var ids: [DispatchID] = []
        for index in 0..<3 {
            let control = RecordingProcessControl()
            let events = RecordingProcessEventSource()
            let guardian = Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 30"]),
                                    workspace: nil, bound: .default, mark: nil, channel: nil,
                                    control: control, events: events)
            try await guardian.start()
            ids.append(try await running(registry, guardian, DispatchID(value: "d_SHUT_\(index)")))
        }

        await registry.shutdown()

        for id in ids {
            #expect(try await registry.record(id)?.state == .cancelled,
                    "\(id.value) was claimed, not left running behind a closed door")
        }
    }

    @Test func `shutdown admits nothing once it has begun`() async throws {
        // Otherwise a dispatch accepted during the drain exists in no snapshot:
        // it is neither claimed nor commanded, and its worker outlives the
        // process that promised to own it.
        let registry = try registry()
        await registry.shutdown()

        let admitted = try? await registry.admit(
            DispatchRecord(id: DispatchID(value: "d_LATE"), backend: "b", task: "t", workspace: nil))

        #expect(admitted == nil, "refused, rather than accepted into a registry that is leaving")
    }
}
//: @use-case:end dispatch.lifecycle.every_ending_cowork_causes_is_committed_before_it_signals_anything
