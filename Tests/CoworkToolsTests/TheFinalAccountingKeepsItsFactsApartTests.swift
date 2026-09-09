//: @use-case:tools.output.the_final_accounting_keeps_its_facts_apart
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.output.the_final_accounting_keeps_its_facts_apart")
struct TheFinalAccountingKeepsItsFactsApartTests {
  @Test func `a clean ending serves its bytes as a complete suffix`() async throws {
    let fields = try await read { rig, record in
      try await rig.stage.output.append(Data("said".utf8), to: .stdout, of: record.id)
      try await rig.stage.output.recordEnding(.eof, for: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
      try await rig.stage.output.seal(record.id)
    }
    #expect(fields["state"] == "available")
    #expect(fields["channel-ending"] == "eof")
    #expect(fields["complete-suffix"] == true)
    #expect(fields["dropped-bytes"] == 0)
  }

  @Test func `a cut channel keeps its bytes and admits an unknown suffix`() async throws {
    let fields = try await read { rig, record in
      try await rig.stage.output.append(Data("said".utf8), to: .stdout, of: record.id)
      try await rig.stage.output.recordEnding(.forcedCutoff, for: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
      try await rig.stage.output.seal(record.id)
    }
    #expect(fields["state"] == "available")
    #expect(fields["channel-ending"] == "forced_cutoff")
    #expect(fields["complete-suffix"] == false)
    #expect(fields["byte-count"] == 4)
  }

  @Test func `an empty channel that ended is empty and never missing`() async throws {
    let fields = try await read { rig, record in
      try await rig.stage.output.append(Data(), to: .stdout, of: record.id)
      try await rig.stage.output.recordEnding(.eof, for: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
      try await rig.stage.output.seal(record.id)
    }
    #expect(fields["state"] == "empty")
    #expect(fields["byte-count"] == 0)
  }

  @Test func `retention loss reads truncated with the exact prefix it took`() async throws {
    let fields = try await read(ceilings: OutputCeilings(liveBytesPerSource: 4)) { rig, record in
      try await rig.stage.output.append(Data("0123456789".utf8), to: .stdout, of: record.id)
      try await rig.stage.output.recordEnding(.eof, for: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
      try await rig.stage.output.seal(record.id)
    }
    #expect(fields["state"] == "truncated")
    #expect(fields["dropped-bytes"] == 6)
    #expect(fields["complete-suffix"] == false, "a kept tail is not the whole answer")
  }

  @Test func `a dispatch nobody sealed is lost to a crash, not empty`() async throws {
    let fields = try await read { rig, record in
      try await rig.stage.output.append(Data("half".utf8), to: .stdout, of: record.id)
      try await rig.stage.records.end(record.id, with: Ending(state: .orphaned, at: Date()))
    }
    #expect(fields["state"] == "lost_to_crash")
    #expect(fields["served"] == "transcript")
  }

  @Test func `a record whose build captured nothing reads never captured`() async throws {
    let fields = try await read { rig, record in
      try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
    }
    #expect(fields["state"] == "never_captured")
    #expect(fields["byte-count"] == 0)
  }

  @Test func `retention loss never changes the verdict`() async throws {
    let rig = try await WriteToolsRig.open(ceilings: OutputCeilings(liveBytesPerSource: 2))
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await rig.stage.output.append(Data("plenty".utf8), to: .stdout, of: record.id)
    try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
    try await rig.stage.output.seal(record.id)
    let status = try #require(readTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_status" })
    let answer = await status.call(arguments: ["id": .string(ToolsRig.id)])
    #expect(answer.value["structuredContent"]["state"] == "succeeded")
    await rig.close()
  }
}

private extension TheFinalAccountingKeepsItsFactsApartTests {
  func read(
    ceilings: OutputCeilings = .none,
    _ arrange: (WriteToolsRig, Record) async throws -> Void,
  ) async throws -> JSON {
    let rig = try await WriteToolsRig.open(ceilings: ceilings)
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await arrange(rig, record)
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_output" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
    ])
    await rig.close()
    return result.value["structuredContent"]
  }
}

//: @use-case:end tools.output.the_final_accounting_keeps_its_facts_apart
