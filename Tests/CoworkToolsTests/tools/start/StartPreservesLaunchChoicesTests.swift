import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.start.start-preserves-launch-choices")
struct StartPreservesLaunchChoicesTests {
  // @use-case:tools.start.start-preserves-launch-choices#unit-tests.forwards
  @Test func forwards() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "owner")
      .first { $0.name == "dispatch_start" })
    let result = await tool.call(arguments: [
      "backend": "cli/model/part",
      "task": "Do work",
      "intent": "Fix the issue",
      "workspace": .null,
    ])
    #expect(result.value["isError"] == false)
    guard case let .startCorrelated(_, launch, row) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing correlated launch")
      return
    }
    #expect(row == "cli")
    #expect(launch.invocation.model == "model/part")
    #expect(launch.invocation.task == "Do work")
    #expect(launch.origin.session == "owner")
    #expect(launch.intent == "Fix the issue")
  }

  // @use-case:end tools.start.start-preserves-launch-choices#unit-tests.forwards

  // @use-case:tools.start.start-preserves-launch-choices#unit-tests.unsupported
  @Test(arguments: [
    "model",
    "workers",
    "teardown",
    "stray",
  ]) func unsupported(key: String) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "owner")
      .first { $0.name == "dispatch_start" })
    var args: JSON = [
      "backend": "cli",
      "task": "Work",
      "intent": "Fix it",
      "workspace": .null,
    ]
    var fields = try #require(args.object)
    fields[key] = "value"
    args = .object(fields)
    #expect(await tool.call(arguments: args).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.start.start-preserves-launch-choices#unit-tests.unsupported

  // @use-case:tools.start.start-preserves-launch-choices#unit-tests.real-launch-and-refusal-keep-connection
  @Test func `real launch and refusal keep connection`() async throws {
    let rig = try await WriteToolsRig.open()
    let tool = try #require(writeTools(daemon: rig.client, session: "ignored")
      .first { $0.name == "dispatch_start" })
    let args: JSON = [
      "backend": "c",
      "task": "Work",
      "intent": "Fix it",
      "workspace": .null,
    ]
    let result = await tool.call(arguments: args)
    #expect(result.value["isError"] == false)
    let id = try #require(result.value["structuredContent"]["id"].string.flatMap(DispatchID.init))
    #expect(try await rig.stage.records.read(id)?.origin == rig.stage.hello().origin)
    let bad = await tool.call(arguments: [
      "backend": "missing",
      "task": "Work",
      "intent": "Fix it",
      "workspace": .null,
    ])
    #expect(bad.value["isError"] == true)
    let after = try await rig.client.call(.status(request: "after", id: id.value))
    guard case .status = after else { Issue.record("launch refusal broke framing")
      await rig.close()
      return
    }
    await rig.close()
  }
  // @use-case:end tools.start.start-preserves-launch-choices#unit-tests.real-launch-and-refusal-keep-connection
}
