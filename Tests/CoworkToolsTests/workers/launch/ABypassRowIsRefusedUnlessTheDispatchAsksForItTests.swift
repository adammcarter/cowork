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
@Suite("workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it")
struct ABypassRowIsRefusedUnlessTheDispatchAsksForItTests {
  // @use-case:workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.a-bypass-row-with-no-approval-argument-is-refused-and-nothing-is-spawned
  @Test func `a bypass row with no approval argument is refused, and nothing is spawned`(
  ) async throws {
    let rig = try await Self.rig(declaring: .bypass)
    let result = try await Self.start(rig, arguments: [:])
    #expect(result.value["isError"] == true)
    let reported = await rig.stage.failures.lines
    #expect(result.value["content"][0]["text"] == "refused: launch.invalid_choice")
    #expect(reported.contains { $0.contains("approval.bypass_not_requested") })
    #expect(await rig.stage.spawner.specs.isEmpty)
    await rig.close()
  }

  // @use-case:end workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.a-bypass-row-with-no-approval-argument-is-refused-and-nothing-is-spawned

  // @use-case:workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.a-bypass-row-the-dispatch-asked-for-launches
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

  // @use-case:end workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.a-bypass-row-the-dispatch-asked-for-launches

  // @use-case:workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.approval-accepts-only-the-word-bypass
  @Test(arguments: ["auto", "allow_list", "BYPASS", ""])
  func `approval accepts only the word bypass`(_ word: String) async throws {
    let daemon = MemoryToolDaemon()
    let result = try await Self.tool(daemon)
      .call(arguments: Self.arguments(["approval": .string(word)]))
    #expect(result.value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty, "a refused word never reaches the daemon")
  }

  // @use-case:end workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.approval-accepts-only-the-word-bypass

  // @use-case:workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.a-row-that-cannot-bypass-refuses-a-dispatch-that-asks-for-it-by-name
  @Test(arguments: [ApprovalPosture.auto, .allowList])
  func `a row that cannot bypass refuses a dispatch that asks for it, by name`(
    posture: ApprovalPosture,
  ) async throws {
    let rig = try await Self.rig(declaring: posture)
    let plain = try await Self.start(rig, arguments: [:])
    #expect(plain.value["isError"] == false, Comment(rawValue: Self.text(plain)))
    let asked = try await Self.start(rig, arguments: ["approval": "bypass"])
    #expect(asked.value["isError"] == true, Comment(rawValue: Self.text(asked)))
    #expect(asked.value["content"][0]["text"] == "refused: launch.invalid_choice")
    let reported = await rig.stage.failures.lines
    #expect(reported.contains { $0.contains("approval.bypass_not_declared") })
    #expect(reported.contains { $0.contains(posture.rawValue) })
    #expect(try await rig.stage.records.list().count == 1, "the refused dispatch left no record")
    await rig.close()
  }
  // @use-case:end workers.launch.a-bypass-row-is-refused-unless-the-dispatch-asks-for-it#unit-tests.a-row-that-cannot-bypass-refuses-a-dispatch-that-asks-for-it-by-name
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
