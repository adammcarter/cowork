//: @use-case:workers.launch.a_bypass_row_is_refused_unless_the_dispatch_asks_for_it
import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

/// Picking a backend by name is not consent. A row whose arguments run without
/// asking is only ever reached by a dispatch that said so.
@Suite("workers.launch.a_bypass_row_is_refused_unless_the_dispatch_asks_for_it")
struct ABypassRowIsRefusedUnlessTheDispatchAsksForItTests {
  @Test func `a bypass row with no approval argument is refused, and nothing is spawned`(
  ) async throws {
    let rig = try await Self.rig(declaring: .bypass)
    let result = try await Self.start(rig, arguments: [:])
    #expect(result.value["isError"] == true)
    #expect(Self.text(result).contains("approval.bypass_not_requested"))
    #expect(await rig.stage.spawner.specs.isEmpty)
    await rig.close()
  }

  @Test func `a bypass row the dispatch asked for launches`() async throws {
    let rig = try await Self.rig(declaring: .bypass)
    let result = try await Self.start(rig, arguments: ["approval": "bypass"])
    #expect(result.value["isError"] == false, Comment(rawValue: Self.text(result)))
    let id = try #require(result.value["structuredContent"]["id"].string.flatMap(DispatchID.init))
    let facts = try #require(try await rig.stage.records.read(id)?.launchFacts)
    #expect(facts.approvalDeclared == "bypass")
    #expect(facts.approvalRequested == "bypass")
    await rig.close()
  }

  @Test(arguments: ["auto", "allow_list", "BYPASS", ""])
  func `approval accepts only the word bypass`(_ word: String) async throws {
    let daemon = MemoryToolDaemon()
    let result = try await Self.tool(daemon)
      .call(arguments: Self.arguments(["approval": .string(word)]))
    #expect(result.value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty, "a refused word never reaches the daemon")
  }

  @Test(arguments: [ApprovalPosture.auto, .allowList])
  func `a row that cannot bypass refuses a dispatch that asks for it, by name`(
    posture: ApprovalPosture,
  ) async throws {
    let rig = try await Self.rig(declaring: posture)
    let plain = try await Self.start(rig, arguments: [:])
    #expect(plain.value["isError"] == false, Comment(rawValue: Self.text(plain)))
    let asked = try await Self.start(rig, arguments: ["approval": "bypass"])
    #expect(asked.value["isError"] == true, Comment(rawValue: Self.text(asked)))
    #expect(Self.text(asked).contains("approval.bypass_not_declared"))
    #expect(Self.text(asked).contains(posture.rawValue))
    #expect(try await rig.stage.records.list().count == 1, "the refused dispatch left no record")
    await rig.close()
  }
}

// MARK: - Helpers

private extension ABypassRowIsRefusedUnlessTheDispatchAsksForItTests {
  static func rig(declaring posture: ApprovalPosture) async throws -> WriteToolsRig {
    var row = LaunchStage.minimalRow()
    row.approval = posture
    return try await WriteToolsRig.open(stage: DaemonStage(
      afterwards: .loads(MockScriptedConfiguration.oneRow(row)),
    ))
  }

  static func tool(_ daemon: any DaemonCalling) throws -> any ToolHandling {
    try #require(writeTools(daemon: daemon, session: "owner")
      .first { $0.name == "dispatch_start" })
  }

  static func arguments(_ extra: [String: JSON]) -> JSON {
    var fields: [String: JSON] = [
      "backend": "c", "task": "Work", "intent": "Prove the posture", "workspace": .null,
    ]
    fields.merge(extra) { _, new in new }
    return .object(fields)
  }

  static func start(
    _ rig: WriteToolsRig, arguments extra: [String: JSON],
  ) async throws -> ToolResult {
    try await tool(rig.client).call(arguments: arguments(extra))
  }

  static func text(_ result: ToolResult) -> String {
    String(decoding: (try? result.value.bytes()) ?? [], as: UTF8.self)
  }
}

//: @use-case:end workers.launch.a_bypass_row_is_refused_unless_the_dispatch_asks_for_it
