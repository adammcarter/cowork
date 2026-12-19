import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

@Suite("tools.status.projects-retained-launch-evidence")
struct ProjectsRetainedLaunchEvidenceTests {
  // @use-case:tools.status.projects-retained-launch-evidence#unit-tests.retained-task
  @Test func `retained task`() async throws {
    let rig = ToolsRig()
    var object = try #require(JSONDecoder().decode(
      JSON.self,
      from: JSONEncoder().encode(ToolsRig.record),
    ).object)
    let task = String(repeating: "雪", count: 300)
    object["task"] = .string(task)
    var record = try JSONDecoder().decode(Record.self, from: Data(JSON.object(object).bytes()))
    record.launchFacts = LaunchFacts(
      model: "m",
      effort: "high",
      workspace: "/work",
      backendFingerprint: "fp",
      workers: "off",
    )
    record.continuation = "PRIVATE-HANDLE"
    await rig.daemon.setResult(.status(record))
    let status = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let fields = status["result"]["structuredContent"]
    #expect(fields["task-characters"] == 300)
    #expect(fields["task-elided-characters"] == 20)
    // The head is 280 whole characters INSIDE the renderer's own frame; the two
    // isolates are cowork's and are not charged to the caller's budget.
    #expect(fields["task-display"].string?.unicodeScalars.first == "\u{2068}")
    #expect(fields["task-display"].string?.unicodeScalars.last == "\u{2069}")
    #expect(fields["task-display"].string?.dropFirst().dropLast().count == 280)
    #expect(fields["task"] == nil)
    #expect(fields["model"] == "m")
    #expect(fields["effort"] == "high")
    #expect(fields["workspace"] == "/work")
    #expect(fields["continuation-handle"] == "present")
    #expect(fields["contract-version"] == "cowork/2")
    #expect(try !String(decoding: fields.bytes(), as: UTF8.self).contains("PRIVATE-HANDLE"))
    let exact = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(ToolsRig.id), "detail": "with_full_task"],
    )
    #expect(exact["result"]["structuredContent"]["task"] == .string(task))
    await rig.close()
  }

  // @use-case:end tools.status.projects-retained-launch-evidence#unit-tests.retained-task

  // @use-case:tools.status.projects-retained-launch-evidence#unit-tests.mint-directives
  @Test func `mint directives`() async throws {
    let rig = try await WriteToolsRig.open()
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_start" })
    let result = await tool.call(arguments: [
      "backend": "c",
      "task": "brief",
      "intent": "test",
      "workspace": .null,
    ])
    let fields = result.value["structuredContent"]
    #expect(fields["next-for"] == fields["id"])
    #expect(fields["next"].string?.contains("dispatch_status") == true)
    #expect(fields["next"].string?.contains(fields["id"].string ?? "-") == true)
    #expect(Self.shellCommandKeys(in: fields).isEmpty)
    await rig.close()
  }

  // @use-case:end tools.status.projects-retained-launch-evidence#unit-tests.mint-directives

  // @use-case:tools.status.projects-retained-launch-evidence#unit-tests.framed-mint
  @Test(arguments: ["dispatch_start", "dispatch_resume"])
  func `framed mint`(tool: String) async throws {
    let launchDaemon = MemoryToolDaemon()
    await launchDaemon
      .setResult(tool == "dispatch_start" ? .started(ToolsRig.record.id) :
        .followedUp(ToolsRig.record.id))
    let handlers = writeTools(daemon: launchDaemon, session: "owner")
    let rig = ToolsRig(custom: handlers)
    let statusDaemon = MemoryToolDaemon()
    var record = ToolsRig.record
    record.task = "retained brief"
    record.launchFacts = LaunchFacts(
      model: "recorded-model",
      effort: "high",
      workspace: "/recorded",
      backendFingerprint: "fingerprint",
      workers: "attached",
    )
    await statusDaemon.setResult(.status(record))
    var arguments: [String: JSON] = ["task": "next brief", "intent": "test", "workspace": .null]
    arguments[tool == "dispatch_start" ? "backend" : "id"] =
      .string(tool == "dispatch_start" ? "c" : ToolsRig.id)
    // What the session renders for work it started: a caller reads it when no
    // task could be made for the work (SDKSession.start's fallback).
    let handler = try #require(handlers.first { $0.name == tool })
    let session = ToolSession(
      daemon: statusDaemon,
      hello: ToolsRig.hello,
      acknowledgingRenderedMessages: false,
    )
    let result = await session.withDirectives(
      handler.call(arguments: .object(arguments)),
      tool: tool,
    )
    let fields = result["structuredContent"]
    #expect(fields["model"] == "recorded-model")
    #expect(fields["task-display"] == "\u{2068}retained brief\u{2069}")
    #expect(Self.shellCommandKeys(in: fields).isEmpty)
    #expect(fields["next"].string?.contains("dispatch_wait") == false)
    let listing = await rig.request("tools/list")
    let schema = try #require(listing["result"]["tools"].array?
      .first { $0["name"] == .string(tool) })
    #expect(schema["outputSchema"]["properties"]["contract-version"]["const"] == "cowork/2")
    #expect(Self.shellCommandKeys(in: schema["outputSchema"]["properties"]).isEmpty)
    await rig.close()
  }

  // @use-case:end tools.status.projects-retained-launch-evidence#unit-tests.framed-mint

  // @use-case:tools.status.projects-retained-launch-evidence#unit-tests.exact-task-boundaries
  @Test(arguments: [
    "",
    String(repeating: "a", count: 5000),
    "a" + String(repeating: "\u{301}", count: 5000),
  ])
  func `exact task boundaries`(task: String) async {
    let rig = ToolsRig()
    var record = ToolsRig.record
    record.task = task
    await rig.daemon.setResult(.status(record))
    let shown = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    let fields = shown["result"]["structuredContent"]
    #expect(fields["task-display"].string?.utf8.count ?? Int.max <= 4096 + 6)
    #expect(fields["task-characters"] == .integer(Int64(task.count)))
    let exact = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(ToolsRig.id), "detail": "with_full_task"],
    )
    #expect(exact["result"]["structuredContent"]["task"] == .string(task))
    await rig.close()
  }

  // @use-case:end tools.status.projects-retained-launch-evidence#unit-tests.exact-task-boundaries

  // @use-case:tools.status.projects-retained-launch-evidence#unit-tests.historical-absence
  @Test func `historical absence`() async {
    let rig = ToolsRig()
    let result = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(ToolsRig.id), "detail": "with_full_task"],
    )
    #expect(result["result"]["isError"] != true)
    #expect(result["result"]["structuredContent"]["task-bound-by"] == "unavailable")
    #expect(result["result"]["structuredContent"]["task-characters"] == .null)
    await rig.close()
  }
  // @use-case:end tools.status.projects-retained-launch-evidence#unit-tests.historical-absence
}

private extension ProjectsRetainedLaunchEvidenceTests {
  /// Every key that hands the caller a shell command to run: a monitor field
  /// by name, or any string that spells a records-root flag.
  static func shellCommandKeys(in fields: JSON) -> [String] {
    (fields.object ?? [:]).compactMap { key, value in
      key.hasPrefix("monitor") || value.string?.contains("--records") == true ? key : nil
    }
  }
}
