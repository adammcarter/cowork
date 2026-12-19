import CoworkContract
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
    let rig = WorkerRig()
    var settled = ConversationJournal()
    settled.phase = .closing
    await rig.daemon.setResult(.conversation(settled))

    await rig.sendCall("finish", id: 2, arguments: [
      "outcome": "succeeded", "summary": "Done", "deliverables": [],
    ])
    rig.hangUpInput()
    await rig.ended()

    #expect(await rig.daemon.recordedAsks.contains { ask in
      if case .declare = ask {
        true
      } else {
        false
      }
    })
    let reply = try #require(rig.messages.first { $0["id"] == 2 })
    #expect(reply["result"]["structuredContent"]["declared"] == true)
  }

  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.report-survives-the-hang-up

  // @use-case:tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.waiting-call-gives-up-on-the-hang-up
  @Test
  func `a call waiting on a person gives up on the hang up and is still answered`() async {
    let clock = ManualClock()
    let rig = WorkerRig(clock: clock)
    var outstanding = ConversationJournal()
    outstanding.questions = [QuestionExchange(number: 1, text: "Which way?")]
    await rig.daemon.setResult(.conversation(outstanding))

    await rig.sendCall("ask_parent", id: 1, arguments: ["question": "Which way?"])
    #expect(await rig.daemon.until { $0.recordedAsks.count >= 2 })
    rig.hangUpInput()
    // The waiting call looks again every quarter second on the rig's dial,
    // turned only while it is parked there, until the session has ended.
    #expect(await ticking(clock, by: .milliseconds(250)) {
      await rig.ended()
      return !Task.isCancelled
    })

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
    await held.called(times: 1)
    rig.hangUpInput()
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(29))
    #expect(clock.sleeping > 0)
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
    #expect(await rig.daemon.until { $0.statusCount == 1 })
    await rig.close()

    #expect(await rig.daemon.cancelled == 1)
    #expect(await rig.daemon.closes == 1)
    #expect(rig.messages.isEmpty)
  }
  // @use-case:end tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does#unit-tests.an-ordinary-session-still-cancels
}

private extension TheWorkerSurfaceAnswersThroughTheSDKAsTheHandRolledServerDoesTests {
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
}
