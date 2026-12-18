import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does",
  .timeLimit(.minutes(1)),
)
struct TheWorkerSurfaceAnswersThroughTheSDKAsTheHandRolledServerDoesTests {
  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.same-catalogue
  @Test
  func `the worker lists its three tools and nothing else`() async throws {
    let rig = WorkerRig()

    let tools = await rig.request("tools/list")["result"]["tools"]

    #expect(try #require(tools.array).map { $0["name"] } == [
      "tell_parent",
      "ask_parent",
      "finish",
    ])
    #expect(tools.array?.allSatisfy { $0["inputSchema"]["additionalProperties"] == false } == true)
    #expect(tools.array?.allSatisfy { $0["annotations"]["title"].string != nil } == true)
    rig.hangUpInput()
    await rig.ended()
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.same-catalogue

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.same-answers
  @Test
  func `tell_parent answers with what it recorded`() async {
    let rig = WorkerRig()
    await rig.daemon.setResult(.conversation(ConversationJournal()))

    await rig.sendCall("tell_parent", id: 7, arguments: ["level": "info", "message": "halfway"])
    let answer = await Self.answer(rig.response(id: 7))
    rig.hangUpInput()
    await rig.ended()

    #expect(answer["isError"] == false)
    #expect(answer["structuredContent"] == Self.toldParent)
    #expect(answer["content"].array?.count == 1)
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.same-answers

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.report-survives-the-hang-up
  @Test
  func `a report posted before the hang up still lands`() async throws {
    let journal = FileManager.default.temporaryDirectory
      .appending(path: "cowork-sdk-hangup-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: journal) }

    let run = try await Self.probe(journal: journal)

    #expect(run.exit == 0)
    let landed = try #require(try? String(contentsOf: journal, encoding: .utf8))
    #expect(landed.contains("declare"))
    let reply = try #require(run.replies.first { $0["id"] == 2 })
    #expect(reply["result"]["structuredContent"]["declared"] == true)
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.report-survives-the-hang-up

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.waiting-call-gives-up-on-the-hang-up
  @Test
  func `a call waiting on a person gives up on the hang up and is still answered`() async {
    let rig = WorkerRig()
    var outstanding = ConversationJournal()
    outstanding.questions = [QuestionExchange(number: 1, text: "Which way?")]
    await rig.daemon.setResult(.conversation(outstanding))

    await rig.sendCall("ask_parent", id: 1, arguments: ["question": "Which way?"])
    #expect(await eventually { await rig.daemon.recordedAsks.count >= 2 })
    rig.hangUpInput()
    await rig.ended()

    let reply = rig.messages.first { $0["id"] == 1 }
    #expect(reply?["result"]["structuredContent"]["waiting"] == false)
    #expect(await rig.hangUp.readerHasGone)
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.waiting-call-gives-up-on-the-hang-up

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.drain-is-bounded
  @Test
  func `a call that never answers holds the hang up for thirty seconds and no longer`() async {
    let clock = ManualClock()
    let held = MockHeldTool()
    let rig = WorkerRig(clock: clock, custom: [held])

    await rig.sendCall("held", id: 1)
    #expect(await eventually { await held.started == 1 })
    rig.hangUpInput()
    #expect(await eventually { clock.sleeping > 0 })
    clock.advance(by: .seconds(29))
    #expect(await eventually { clock.sleeping > 0 })
    #expect(rig.messages.isEmpty)
    clock.advance(by: .seconds(1))
    await rig.ended()

    #expect(!rig.messages.contains { $0["id"] == 1 && $0["result"] != .null })
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.drain-is-bounded

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-ordinary-session-still-cancels
  @Test
  func `a parent session through the SDK still cancels its calls on end of input`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()

    await rig.send([
      "jsonrpc": "2.0", "id": 1, "method": "tools/call",
      "params": [
        "name": "dispatch_status",
        "arguments": ["id": .string(ToolsRig.id)],
        "_meta": .object(ToolsRig.statelessMeta),
      ],
    ])
    #expect(await eventually { await rig.daemon.statusCount == 1 })
    await rig.close()

    #expect(await rig.daemon.cancelled == 1)
    #expect(await rig.daemon.closes == 1)
    #expect(rig.messages.isEmpty)
  }
  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-ordinary-session-still-cancels
}

private extension TheWorkerSurfaceAnswersThroughTheSDKAsTheHandRolledServerDoesTests {
  struct Run {
    let replies: [JSON]
    let exit: Int32?
  }

  /// What tell_parent's answer carries in its structured content.
  static let toldParent: JSON = [
    "maximum": 4096,
    "sent": 0,
  ]

  /// What a caller reads from a tool's answer, and nothing the SDK adds
  /// around it.
  static func answer(_ response: JSON) -> JSON {
    let result = response["result"]
    return [
      "content": result["content"],
      "structuredContent": result["structuredContent"],
      "isError": result["isError"].boolean.map(JSON.bool) ?? false,
    ]
  }

  /// The worker surface in its own process on real stdio: one `finish`, and
  /// stdin closed straight after it, as a harness winding down closes it.
  static func probe(journal: URL) async throws -> Run {
    let path = try #require(PackageRoot.product("MCPProbe"), "MCPProbe must be built")
    let finish: JSON = ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": [
      "name": "finish",
      "arguments": ["outcome": "succeeded", "summary": "Done", "deliverables": []],
      "_meta": .object(ToolsRig.statelessMeta),
    ]]
    let bytes: [UInt8] = try finish.bytes() + [10]
    let environment = [
      "COWORK_DISPATCH_ID": ToolsRig.id,
      "COWORK_PROBE_JOURNAL": journal.path,
    ]
    let child = try await ProcessSpawner().spawn(ProcessSpec(
      executable: URL(filePath: path).path,
      arguments: [],
      environment: environment,
      stdin: Data(bytes),
      keepInputOpen: false,
    ))
    let timeout = Task {
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled {
        await child.stop(gracePeriod: .zero)
      }
    }
    var cache = LineFrames()
    var replies: [JSON] = []
    var exit: Int32?
    for await event in child.events {
      if case let .output(.stdout, data) = event {
        replies += decoded(cache.take(data))
      }
      if case let .exited(code) = event {
        exit = code
      }
    }
    timeout.cancel()
    return Run(replies: replies, exit: exit)
  }

  static func decoded(_ frames: [Framed]) -> [JSON] {
    frames.compactMap { frame in
      guard case let .message(line) = frame else { return nil }
      return try? JSONDecoder().decode(JSON.self, from: Data(line.utf8))
    }
  }
}
