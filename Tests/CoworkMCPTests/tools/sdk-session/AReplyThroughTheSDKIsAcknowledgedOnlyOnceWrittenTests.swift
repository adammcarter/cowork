import CoworkContract
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written",
  .timeLimit(.minutes(1)),
)
struct AReplyThroughTheSDKIsAcknowledgedOnlyOnceWrittenTests {
  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.written-then-acknowledged
  @Test
  func `a written status is acknowledged once with its id and count`() async {
    let session = Self.session()

    let reply = await session.rig.call("status")

    #expect(reply["result"]["content"].array?.isEmpty == false)
    #expect(await session.daemon.until { $0.acknowledgements == 1 })
    await session.rig.close()
    #expect(await session.daemon.shown == ["\(ToolsRig.id)#2"])
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.written-then-acknowledged

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.failed-write
  @Test
  func `a write that fails is never acknowledged`() async {
    let session = Self.session(room: .none)

    session.rig.send("status", id: 1)
    #expect(await session.rig.output.until { $0.pushAttempts > 0 })
    session.rig.output.fail(with: .theFarEndHasGone)
    session.rig.output.makeRoom()

    #expect(await session.rig.output.until { $0.releases > 0 })
    await session.rig.close()
    #expect(await session.daemon.acknowledgements == 0)
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.failed-write

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.held-until-room
  @Test
  func `nothing is acknowledged while the answer waits for room`() async {
    let session = Self.session(room: .none)

    session.rig.send("status", id: 1)
    #expect(await session.rig.output.until { $0.waitingForRoom > 0 }, "the answer is held")
    #expect(await session.daemon.acknowledgements == 0)
    session.rig.output.makeRoom()

    #expect(await session.daemon.until { $0.acknowledgements == 1 })
    #expect(session.rig.messages.contains { $0["id"] == 1 })
    await session.rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.held-until-room

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.caller-gone-first
  @Test
  func `an answer the caller left before it was written is never acknowledged`() async {
    let session = Self.session(room: .none)

    session.rig.send("status", id: 1)
    #expect(await session.rig.output.until { $0.waitingForRoom > 0 }, "the answer is held")
    await session.rig.close()

    #expect(session.rig.messages.isEmpty)
    #expect(await session.daemon.acknowledgements == 0)
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.caller-gone-first

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.task-answer
  @Test
  func `a task's answer read through tasks get is acknowledged with its id and count`(
  ) async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    await daemon.converse(messages: 2)
    await daemon.reckon(.awaitingInput(turn: 1))
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: writeTools(daemon: daemon, session: session, clock: clock),
      acknowledgingRenderedMessages: true,
      declaringTasks: true,
      clock: clock,
    )

    let created = await rig.call("dispatch_start", arguments: [
      "backend": "backend", "task": "Talk", "intent": "Talk", "workspace": .null,
    ])
    let id = try #require(created["result"]["taskId"].string)
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)["status"]
      == "completed"

    _ = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(finished)
    #expect(await daemon.until { $0.shown.contains("\(MockTaskDaemon.dispatch.value)#2") })
    #expect(await daemon.shown.allSatisfy { $0 == "\(MockTaskDaemon.dispatch.value)#2" })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.task-answer

  // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.cancelled-task-answer
  @Test
  func `a cancelled task read through tasks get acknowledges the count its message carried`(
  ) async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    await daemon.converse(messages: 2)
    await daemon.reckon(.ended(Ending(state: .cancelled, at: Date(timeIntervalSince1970: 3000))))
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: writeTools(daemon: daemon, session: session, clock: clock),
      acknowledgingRenderedMessages: true,
      declaringTasks: true,
      clock: clock,
    )

    let created = await rig.call("dispatch_start", arguments: [
      "backend": "backend", "task": "Talk", "intent": "Talk", "workspace": .null,
    ])
    let id = try #require(created["result"]["taskId"].string)
    let ended = await rig.settled(task: id, clock: clock, daemon: daemon)

    _ = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(ended["status"] == "cancelled")
    #expect(ended["statusMessage"].string?.contains(#""observed-messages":2"#) == true)
    #expect(await daemon.until { $0.shown.contains("\(MockTaskDaemon.dispatch.value)#2") })
    #expect(await daemon.shown.allSatisfy { $0 == "\(MockTaskDaemon.dispatch.value)#2" })
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#unit-tests.cancelled-task-answer
}

private extension AReplyThroughTheSDKIsAcknowledgedOnlyOnceWrittenTests {
  struct Session {
    let rig: ServedSessionRig
    let daemon: MockBinaryDaemon
  }

  /// A session that acknowledges what it renders, answering a
  /// status that observed two of `ToolsRig.id`'s messages.
  static func session(room: MemoryChannel.Room = .unlimited) -> Session {
    let daemon = MockBinaryDaemon()
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: [MockRenderedStatusTool()],
      output: MemoryChannel(room: room),
      acknowledgingRenderedMessages: true,
    )
    return Session(rig: rig, daemon: daemon)
  }
}
