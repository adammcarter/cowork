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
@Suite
struct QueuedStateTests {

    private let helper = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)

    private func dispatcher(_ records: DispatchRecords, spawner: Spawner = SpawnerSpy()) -> Dispatcher {
        Dispatcher(configuration: Configuration(backends: ["helper": helper]),
                   records: records, spawner: spawner, workspaces: WorkspacesStub())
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

    @Test func `what is written down before the worker starts says queued`() throws {
        // The claim ADR 021 clause 4 actually makes: the record is durable
        // BEFORE work begins. What is durable at that moment must therefore
        // say the work has not begun.
        let records = DispatchRecordsSpy()
        try dispatcher(records).dispatch(task: "work", backend: "helper",
                                         workspace: .unconfined)

        #expect(records.writes.first?.state == .queued)
        // And that it did not STAY queued: without this the test passes against
        // an implementation that never marks the handoff at all.
        #expect(records.records.first?.state == .succeeded)
    }

    @Test func `many concurrent dispatches are each born queued`() async throws {
        let records = DispatchRecordsSpy()
        let dispatcher = dispatcher(records)

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<50 {
                group.addTask {
                    _ = try? dispatcher.dispatch(task: "work", backend: "helper",
                                                 workspace: .unconfined)
                }
            }
        }

        #expect(records.writes.count == 50)
        #expect(records.writes.allSatisfy { $0.state == .queued })
        // And every one moved on: a test that only checks how they were born
        // passes against an implementation that never starts any of them.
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

    @Test func `a worker that never started ends failed, from queued`() throws {
        // Clause 1: launch or setup failure may end directly from `queued`.
        // The record never claimed a worker existed, and its ending says so.
        let records = DispatchRecordsSpy()

        #expect(throws: Dispatcher.Failure.self) {
            try dispatcher(records, spawner: SpawnerSpy(refuses: true))
                .dispatch(task: "work", backend: "helper", workspace: .unconfined)
        }

        let record = try #require(records.records.first)
        #expect(records.writes.first?.state == .queued, "it never claimed to be running")
        #expect(record.state == .failed)
        #expect(record.verdict?.diagnostics.contains("cli.did-not-start") == true)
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
