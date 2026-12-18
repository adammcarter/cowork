import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written",
  .timeLimit(.minutes(1)),
)
struct AReplyThroughTheSDKIsAcknowledgedOnlyOnceWrittenTests {
  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.written-then-acknowledged
  @Test(arguments: [false, true])
  func `a written status is acknowledged once with its id and count`(throughSDK: Bool) async {
    let session = Self.session(throughSDK: throughSDK)

    let reply = await session.rig.call("status")

    #expect(reply["result"]["content"].array?.isEmpty == false)
    #expect(await eventually { await session.daemon.acknowledgements == 1 })
    await session.rig.close()
    #expect(await session.daemon.shown == ["\(ToolsRig.id)#2"])
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.written-then-acknowledged

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.failed-write
  @Test(arguments: [false, true])
  func `a write that fails is never acknowledged`(throughSDK: Bool) async {
    let session = Self.session(throughSDK: throughSDK, room: .none)

    session.rig.send("status", id: 1)
    #expect(await eventually { session.rig.output.pushAttempts > 0 })
    session.rig.output.fail(with: .theFarEndHasGone)
    session.rig.output.makeRoom()

    #expect(await eventually { session.rig.output.releases > 0 })
    await session.rig.close()
    #expect(await session.daemon.acknowledgements == 0)
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.failed-write

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.held-until-room
  @Test(arguments: [false, true])
  func `nothing is acknowledged while the answer waits for room`(throughSDK: Bool) async {
    let session = Self.session(throughSDK: throughSDK, room: .none)

    session.rig.send("status", id: 1)
    #expect(await eventually { session.rig.output.waitedForRoom > 2 })
    #expect(await session.daemon.acknowledgements == 0)
    session.rig.output.makeRoom()

    #expect(await eventually { await session.daemon.acknowledgements == 1 })
    #expect(session.rig.messages.contains { $0["id"] == 1 })
    await session.rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.held-until-room

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.caller-gone-first
  @Test(arguments: [false, true])
  func `an answer the caller left before it was written is never acknowledged`(
    throughSDK: Bool,
  ) async {
    let session = Self.session(throughSDK: throughSDK, room: .none)

    session.rig.send("status", id: 1)
    #expect(await eventually { session.rig.output.waitedForRoom > 2 })
    await session.rig.close()

    #expect(session.rig.messages.isEmpty)
    #expect(await session.daemon.acknowledgements == 0)
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.caller-gone-first

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.task-answer
  @Test
  func `a task's answer read through tasks get is acknowledged with its id and count`(
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.converse(messages: 2)
    await daemon.reckon(.awaitingInput(turn: 1))
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      throughSDK: true,
      daemon: daemon,
      handlers: writeTools(daemon: daemon, session: session),
      acknowledgingRenderedMessages: true,
      declaringTasks: true,
    )

    let created = await rig.call("dispatch_start", arguments: [
      "backend": "backend", "task": "Talk", "intent": "Talk", "workspace": .null,
    ])
    let id = try #require(created["result"]["taskId"].string)
    let finished = await eventually {
      await rig.request("tasks/get", params: ["taskId": .string(id)])["result"]["status"]
        == "completed"
    }

    _ = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(finished)
    #expect(await eventually {
      await daemon.shown.contains("\(MockTaskDaemon.dispatch.value)#2")
    })
    #expect(await daemon.shown.allSatisfy { $0 == "\(MockTaskDaemon.dispatch.value)#2" })
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.task-answer
}

private extension AReplyThroughTheSDKIsAcknowledgedOnlyOnceWrittenTests {
  struct Session {
    let rig: ServedSessionRig
    let daemon: MockBinaryDaemon
  }

  /// A session on one server that acknowledges what it renders, answering a
  /// status that observed two of `ToolsRig.id`'s messages.
  static func session(
    throughSDK: Bool,
    room: MemoryChannel.Room = .unlimited,
  ) -> Session {
    let daemon = MockBinaryDaemon()
    let rig = ServedSessionRig(
      throughSDK: throughSDK,
      daemon: daemon,
      handlers: [MockRenderedStatusTool()],
      output: MemoryChannel(room: room),
      acknowledgingRenderedMessages: true,
    )
    return Session(rig: rig, daemon: daemon)
  }
}
