import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Foundation
import Testing
import TestSupport

/// Containment is a fact of its own: it is persisted with the completion, it is
/// reported beside the state rather than inside it, and a path that ran no
/// survey admits `unchecked` instead of borrowing `clean`.
@Suite("workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome")
struct AContainmentVerdictNeverRewritesTheWorkersOutcomeTests {
  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-success-beside-a-survivor-is-neither-softened-nor-hidden
  @Test func `a success beside a survivor is neither softened nor hidden`() async throws {
    let records = MemoryRecordStore()
    let record = try await Self.running(records)
    let settlement = Settlements.recording(
      record.id,
      records: records,
      output: MemoryOutputStore(records: records),
    )
    await settlement.settle(
      Ending(state: .succeeded, at: Date(), exitStatus: 0),
      containment: .survivors(1),
    )
    _ = try await settlement.settled()
    let settled = try #require(await records.read(record.id))
    #expect(settled.ending?.state == .succeeded, "the success is not softened")
    #expect(settled.containment == .survivors(1), "the survivors are not hidden behind it")
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-success-beside-a-survivor-is-neither-softened-nor-hidden

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-path-that-ran-no-survey-says-unchecked-and-never-borrows-clean
  @Test func `a path that ran no survey says unchecked and never borrows clean`() async throws {
    let records = MemoryRecordStore()
    let record = try await Self.running(records)
    let settlement = Settlements.recording(
      record.id,
      records: records,
      output: MemoryOutputStore(records: records),
    )
    // The spelling every endpoint, prevented launch and owner loss uses.
    await settlement.settle(
      Ending(state: .succeeded, at: Date()),
      processObserved: false,
    )
    _ = try await settlement.settled()
    #expect(await records.read(record.id)?.containment == .unchecked)
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-path-that-ran-no-survey-says-unchecked-and-never-borrows-clean

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.pending-is-the-live-question-and-is-never-conflated-with-unchecked
  @Test func `pending is the live question and is never conflated with unchecked`() async throws {
    let records = MemoryRecordStore()
    let record = try await Self.running(records)
    #expect(await records.read(record.id)?.containment == .pending)
    #expect(record.containment == .pending)
    var ended = record
    ended.ending = Ending(state: .failed, at: Date())
    #expect(ended.containment == .unchecked, "an ending with no completion never claims a survey")
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.pending-is-the-live-question-and-is-never-conflated-with-unchecked

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.the-closed-vocabulary-survives-a-round-trip-through-the-record-file
  @Test func `the closed vocabulary survives a round trip through the record file`() throws {
    for verdict in [
      Containment.pending,
      .unchecked,
      .clean,
      .survivors(3),
      .fault,
    ] {
      let bytes = try JSONEncoder().encode(Completion(
        at: Date(timeIntervalSince1970: 0),
        processObserved: true,
        containment: verdict,
      ))
      #expect(try JSONDecoder().decode(Completion.self, from: bytes).containment == verdict)
      #expect(String(decoding: bytes, as: UTF8.self).contains("\"\(verdict)\""))
    }
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.the-closed-vocabulary-survives-a-round-trip-through-the-record-file

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-spelling-outside-the-vocabulary-is-refused-rather-than-guessed
  @Test func `a spelling outside the vocabulary is refused rather than guessed`() {
    #expect(Containment("survivors(0)") == nil)
    #expect(Containment("survivors(x)") == nil)
    #expect(Containment("Clean") == nil)
    #expect(Containment("survivors(2)") == .survivors(2))
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-spelling-outside-the-vocabulary-is-refused-rather-than-guessed

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.status-reports-containment-beside-the-state-never-inside-it
  @Test func `status reports containment beside the state, never inside it`() async {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: record.startedAt, exitStatus: 0)
    record.completion = Completion(
      at: record.startedAt,
      processObserved: true,
      containment: .survivors(2),
    )
    await rig.daemon.setResult(.status(record))
    let fields = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(ToolsRig.id)],
    )["result"]["structuredContent"]
    #expect(fields["state"] == "succeeded")
    #expect(fields["containment"] == "survivors(2)")
    await rig.close()
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.status-reports-containment-beside-the-state-never-inside-it

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-task-answer-and-list-carry-the-same-key-as-status
  @Test func `a task's answer and a list row carry the same key as status`() async throws {
    var record = ToolsRig.record
    record.ending = Ending(state: .failed, at: record.startedAt, exitStatus: 7)
    record.completion = Completion(
      at: record.startedAt,
      processObserved: true,
      containment: .fault,
    )
    let ended = try #require(record.ending)
    let watched = try await Self.taskAnswer(ending: ended, completion: #require(record.completion))
    #expect(watched["wait"]["reason"] == "ended")
    #expect(watched["containment"] == "fault")
    #expect(watched["state"] == "failed")

    let listing = ToolsRig()
    await listing.daemon.setResult(.listed(
      token: "snapshot",
      records: [record],
      nextOffset: nil,
      refusals: [],
    ))
    let rows = await listing.call(
      "dispatch_list",
      arguments: ["scope": "session"],
    )["result"]["structuredContent"]["dispatches"]
    #expect(rows[0]["containment"] == "fault")
    #expect(rows[0]["state"] == "failed")
    await listing.close()
  }

  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-task-answer-and-list-carry-the-same-key-as-status

  // @use-case:workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-live-dispatch-reports-pending-through-the-tools
  @Test func `a live dispatch reports pending through the tools`() async {
    let rig = ToolsRig()
    let fields = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(ToolsRig.id)],
    )["result"]["structuredContent"]
    #expect(fields["state"] == "running")
    #expect(fields["containment"] == "pending")
    await rig.close()
  }
  // @use-case:end workers.containment.a-containment-verdict-never-rewrites-the-workers-outcome#unit-tests.a-live-dispatch-reports-pending-through-the-tools
}

private extension AContainmentVerdictNeverRewritesTheWorkersOutcomeTests {
  static func running(_ records: MemoryRecordStore) async throws -> Record {
    let record = ToolsRig.record
    try await records.create(record)
    return record
  }

  /// What a launch's task completes with once its dispatch ended as `ending`
  /// and its completion surveyed `completion`.
  static func taskAnswer(ending: Ending, completion: Completion) async throws -> JSON {
    let daemon = MockTaskDaemon()
    await daemon.reckon(.ended(ending))
    await daemon.complete(completion)
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      throughSDK: true,
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session),
      declaringTasks: true,
    )

    let created = await rig.call("dispatch_start", arguments: [
      "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
    ])
    let task = try #require(
      created["result"]["task"]["taskId"].string ?? created["result"]["taskId"].string,
    )
    _ = await eventually(within: .seconds(10)) {
      await rig.request("tasks/get", params: ["taskId": .string(task)])["result"]["status"]
        != "working"
    }
    let finished = await rig.request("tasks/get", params: ["taskId": .string(task)])["result"]
    await rig.close()
    return finished["result"]["structuredContent"]
  }
}
