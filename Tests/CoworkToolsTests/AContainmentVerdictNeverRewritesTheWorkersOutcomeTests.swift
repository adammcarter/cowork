//: @use-case:workers.containment.a_containment_verdict_never_rewrites_the_workers_outcome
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
@Suite("workers.containment.a_containment_verdict_never_rewrites_the_workers_outcome")
struct AContainmentVerdictNeverRewritesTheWorkersOutcomeTests {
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

  @Test func `pending is the live question and is never conflated with unchecked`() async throws {
    let records = MemoryRecordStore()
    let record = try await Self.running(records)
    #expect(await records.read(record.id)?.containment == .pending)
    #expect(record.containment == .pending)
    var ended = record
    ended.ending = Ending(state: .failed, at: Date())
    #expect(ended.containment == .unchecked, "an ending with no completion never claims a survey")
  }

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

  @Test func `a spelling outside the vocabulary is refused rather than guessed`() {
    #expect(Containment("survivors(0)") == nil)
    #expect(Containment("survivors(x)") == nil)
    #expect(Containment("Clean") == nil)
    #expect(Containment("survivors(2)") == .survivors(2))
  }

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

  @Test func `wait and list carry the same key as status`() async throws {
    var record = ToolsRig.record
    record.ending = Ending(state: .failed, at: record.startedAt, exitStatus: 7)
    record.completion = Completion(
      at: record.startedAt,
      processObserved: true,
      containment: .fault,
    )
    let waiting = ToolsRig()
    try await waiting.daemon.setWaitResult(.ended(#require(record.ending)))
    await waiting.daemon.setResult(.status(record))
    let waited = await waiting.call(
      "dispatch_wait",
      arguments: ["id": .string(ToolsRig.id)],
    )["result"]["structuredContent"]
    #expect(waited["wait"]["reason"] == "ended")
    #expect(waited["containment"] == "fault")
    #expect(waited["state"] == "failed")
    await waiting.close()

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
}

private extension AContainmentVerdictNeverRewritesTheWorkersOutcomeTests {
  static func running(_ records: MemoryRecordStore) async throws -> Record {
    let record = ToolsRig.record
    try await records.create(record)
    return record
  }
}

//: @use-case:end workers.containment.a_containment_verdict_never_rewrites_the_workers_outcome
