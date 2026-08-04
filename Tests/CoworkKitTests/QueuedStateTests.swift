@testable import CoworkKit
import Foundation
import Testing

/// The window before a worker exists.
///
/// `dispatch` writes the durable record and *then* spawns. ADR 021 clause 4
/// requires exactly that order — no worker exists without a durable record —
/// and ADR 018 clause 1 gives that window its own name: `queued` means the
/// record exists and nothing has been handed the task yet.
///
/// Until now the record claimed `running` for that whole window. A crash there
/// was indistinguishable from a crash mid-run, and the two want opposite
/// responses: nothing was disclosed and nothing ran, so one is safe to retry —
/// the other may already have done half the work.
//: @use-case:dispatch.lifecycle.the_window_before_a_worker_exists_is_its_own_state
@Suite
struct QueuedStateTests {

    private let helper = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)

    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    /// A dispatcher and the registry its dispatches are answerable to.
    ///
    /// The registry is handed back because `dispatch` returns while the worker
    /// is still going now: a test that read the record straight afterwards
    /// would be racing it, so it waits on the registry instead.
    private func dispatching(into records: DispatchRecords) -> (Dispatcher, Registry) {
        let registry = Registry(records: records, owner: Epoch.minted())
        return (Dispatcher(configuration: Configuration(backends: ["helper": helper]),
                           registry: registry, control: control,
                           events: { [events] in events }, workspaces: WorkspacesStub()),
                registry)
    }

    /// End every worker these tests started, and wait for each dispatch to be
    /// finished with. Nothing a fake worker does arrives until a test says it
    /// did, so a dispatch stays live until here.
    private func endEveryWorker(_ registry: Registry, _ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids {
            _ = await registry.wait(id, for: .seconds(10))
        }
    }

    // MARK: Being born

    @Test func `a record is born queued, not running`() {
        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)

        #expect(record.state == .queued)
    }

    @Test func `queued is not terminal, and neither is running`() {
        #expect(!DispatchState.queued.isTerminal)
        #expect(!DispatchState.running.isTerminal)
    }

    @Test func `what is written down before the worker starts says queued`() async throws {
        // The claim ADR 021 clause 4 actually makes: the record is durable
        // BEFORE work begins. What is durable at that moment must therefore
        // say the work has not begun.
        let records = DispatchRecordsSpy()
        let (dispatcher, registry) = dispatching(into: records)
        let id = try await dispatcher.dispatch(task: "work", backend: "helper",
                                               workspace: .unconfined)

        #expect(records.writes.first?.state == .queued)
        // And that it did not STAY queued: without this the test passes against
        // an implementation that never marks the handoff at all.
        await endEveryWorker(registry, [id])
        #expect(records.records.first?.state == .succeeded)
    }

    @Test func `many concurrent dispatches are each born queued`() async throws {
        let records = DispatchRecordsSpy()
        let (dispatcher, registry) = dispatching(into: records)

        let ids = await withTaskGroup(of: DispatchID?.self) { group in
            for _ in 0..<50 {
                group.addTask {
                    try? await dispatcher.dispatch(task: "work", backend: "helper",
                                                   workspace: .unconfined)
                }
            }
            return await group.reduce(into: [DispatchID]()) { collected, id in
                if let id { collected.append(id) }
            }
        }

        #expect(records.writes.count == 50)
        #expect(records.writes.allSatisfy { $0.state == .queued })
        // And every one moved on: a test that only checks how they were born
        // passes against an implementation that never starts any of them.
        await endEveryWorker(registry, ids)
        #expect(records.records.allSatisfy { $0.state.isTerminal })
    }

    // MARK: Becoming running

    @Test func `a record becomes running only once something has the task`() {
        // Both halves, deliberately. Asserting only the end state cannot tell
        // "it transitioned" from "it was born running and nothing happened" —
        // which is exactly what a neutered implementation looked like when
        // this test was first run against one.
        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)

        #expect(record.state == .queued, "before")
        #expect(record.started().state == .running, "after")
    }

    @Test func `starting is one-way — a running dispatch never goes back to queued`() {
        // Otherwise a retry could quietly rewind a dispatch whose worker had
        // already been given the task, and cowork would offer it again.
        let started = DispatchRecord(id: DispatchID(), backend: "helper",
                                     task: "work", workspace: nil).started()

        // The WHOLE record is unchanged. Asserting only the state passes
        // against a `started()` that indiscriminately forces running.
        #expect(started.started() == started)
    }

    @Test func `a settled record is not dragged back to running`() {
        let settled = DispatchRecord(id: DispatchID(), backend: "helper",
                                     task: "work", workspace: nil)
            .settled(as: Verdict(state: .succeeded, strength: .exitCodeOnly))

        #expect(settled.started().state == .succeeded,
                "an ending is committed; nothing reopens it")
    }

    // MARK: Ending from the window itself — ADR 018 clause 1

    @Test func `a worker that never started ends failed, from queued`() async throws {
        // Clause 1: launch or setup failure may end directly from `queued`.
        // The record never claimed a worker existed, and its ending says so.
        let records = DispatchRecordsSpy()
        let (dispatcher, _) = dispatching(into: records)
        control.willRefuseToSpawn()

        await #expect(throws: Dispatcher.Failure.self) {
            try await dispatcher.dispatch(task: "work", backend: "helper",
                                          workspace: .unconfined)
        }

        let record = try #require(records.records.first)
        #expect(records.writes.first?.state == .queued, "it never claimed to be running")
        #expect(record.state == .failed)
        #expect(record.verdict?.diagnostics.contains("launch.failed") == true)
    }

    // MARK: What survives a crash — ADR 021

    @Test func `the durable store reads a queued record back`() throws {
        // The record that exists in the crash window is the whole point of
        // writing one. A store that could not read it back would reject
        // exactly the evidence ADR 021 clause 4 exists to preserve — and it
        // did: `running` was hardcoded as the only verdict-less state.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-queued-\(UUID().uuidString)")
        let store = try FileSystemDispatchRecords(root: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)
        try store.write(record)

        #expect(try store.record(record.id)?.state == .queued)
    }

    @Test func `the store refuses a state it cannot rebuild rather than guessing`() throws {
        // The opposite mistake to the one above, and the worse one. A decoder
        // that accepted any non-terminal state would rebuild an unknown one as
        // whatever the rebuild happens to start as — silently, and wrongly.
        // Found by review: `awaiting_input` is exactly that case, waiting.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-unrebuildable-\(UUID().uuidString)")
        let store = try FileSystemDispatchRecords(root: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        let record = DispatchRecord(id: DispatchID(), backend: "helper",
                                    task: "work", workspace: nil)
        try store.write(record)

        // Rewrite the stored state to a verdict-less one this build cannot
        // reconstruct, exactly as a newer cowork's record would look.
        let file = directory.appendingPathComponent(record.id.value)
            .appendingPathComponent("record.json")
        let doctored = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "\"queued\"", with: "\"needs_input\"")
        try doctored.write(to: file, atomically: true, encoding: .utf8)

        #expect(throws: DispatchRecordFault.self) { _ = try store.record(record.id) }
    }
}
//: @use-case:end dispatch.lifecycle.the_window_before_a_worker_exists_is_its_own_state
