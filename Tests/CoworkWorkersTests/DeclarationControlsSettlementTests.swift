//: @use-case:workers.outcomes.declaration_controls_settlement
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.outcomes.declaration_controls_settlement")
struct DeclarationControlsSettlementTests {
  @Test(arguments: [DispatchState.succeeded, .failed, .needsInput, .blocked])
  func `declaration wins`(_ state: DispatchState) async throws {
    let records = MemoryRecordStore()
    var record = ToolsRig.record
    record.verdictRule = "declared_result"
    try await records.create(record)
    _ = try await records.converse(
      record.id,
      .declare(DeclaredOutcome(outcome: state, summary: "Done", deliverables: [])),
    )
    let output = MemoryOutputStore(records: records)
    let settler = Settlements.recording(record.id, records: records, output: output)
    await settler.settle(Ending(
      state: .failed,
      at: Date(),
      exitStatus: 0,
      reason: "stream.result.absent",
    ))
    #expect(try await settler.settled().state == state)
    #expect(await records.read(record.id)?.ending?.exitStatus == 0)
    #expect(await records.read(record.id)?.completion != nil)
  }

  @Test func `contradictory success retains both facts`() async throws {
    let records = MemoryRecordStore()
    var record = ToolsRig.record
    record.verdictRule = "declared_result"
    try await records.create(record)
    _ = try await records.converse(
      record.id,
      .declare(DeclaredOutcome(outcome: .succeeded, summary: "Done", deliverables: [])),
    )
    try await records.end(record.id, with: Ending(state: .failed, at: Date(), exitStatus: 7))
    let ending = try #require(await records.read(record.id)?.ending)
    #expect(ending.state == .failed)
    #expect(ending.reason?.contains("succeeded") == true)
    #expect(ending.reason?.contains("7") == true)
  }

  @Test(arguments: [DispatchState.needsInput, .blocked])
  func `selected teardown actually runs`(_ state: DispatchState) async throws {
    var row = LaunchChoicesStage.row()
    row.verdict = .declaredResult
    let stage = LaunchChoicesStage(row: row, script: .init(lingers: .milliseconds(200)))
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(
        command: ["/bin/true"],
        on: ["succeeded", state.rawValue],
      ),
    )
    _ = try await stage.records.converse(
      handle.id,
      .declare(DeclaredOutcome(outcome: state, summary: "Help", deliverables: [])),
    )
    #expect(try await handle.settled().state == state)
    #expect(await stage.workspaces.reclaimed.count == 1)
    #expect(await stage.spawner.specs.count == 2)
  }

  @Test(arguments: ["declared_result", "exit_code"])
  func `cancellation wins`(_ rule: String) async throws {
    let store = MemoryRecordStore()
    var record = ToolsRig.record
    record.verdictRule = rule
    try await store.create(record)
    _ = try await store.converse(
      record.id,
      .declare(DeclaredOutcome(outcome: .succeeded, summary: "Done", deliverables: [])),
    )
    try await store.end(record.id, with: Ending(state: .cancelled, at: Date()))
    #expect(await store.read(record.id)?.ending?.state == .cancelled)
  }

  @Test func `exit code row keeps its rule`() async throws {
    let store = MemoryRecordStore()
    var record = ToolsRig.record
    record.verdictRule = "exit_code"
    try await store.create(record)
    _ = try await store.converse(
      record.id,
      .declare(DeclaredOutcome(outcome: .failed, summary: "Reported failure", deliverables: [])),
    )
    try await store.end(record.id, with: Ending(state: .succeeded, at: Date(), exitStatus: 0))
    #expect(await store.read(record.id)?.ending?.state == .succeeded)
    #expect(await store.read(record.id)?.declaredOutcome?.outcome == .failed)
  }
}

//: @use-case:end workers.outcomes.declaration_controls_settlement
