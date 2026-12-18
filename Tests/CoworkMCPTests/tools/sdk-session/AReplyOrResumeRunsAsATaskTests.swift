import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.a-reply-or-resume-runs-as-a-task", .timeLimit(.minutes(1)))
struct AReplyOrResumeRunsAsATaskTests {
  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.reply-delivered-then-watched
  @Test(arguments: Self.replies)
  func `a reply is delivered, then watched as a reply task on the same dispatch`(
    arguments: JSON,
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let reply = await rig.call("dispatch_reply", arguments: arguments)
    let task = Self.task(reply)
    let id = try #require(task["taskId"].string)

    #expect(task["status"] == "working")
    #expect(task["pollIntervalMs"] == 10000)
    #expect(task["ttlMs"] == .null)
    #expect(await eventually { await daemon.notes[id] != nil })
    #expect(await daemon.notes[id]?.watch == .reply)
    #expect(await daemon.notes[id]?.dispatch == MockTaskDaemon.dispatch)
    let asks = await daemon.asks
    let delivered = try #require(asks.firstIndex(of: "conversation"))
    let noted = try #require(asks.firstIndex(of: "noteTask"))
    #expect(delivered < noted, "the reply is delivered before the task is noted")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.reply-delivered-then-watched

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.resume-watches-the-follow-up
  @Test
  func `a resume is watched as a resume task on the follow-up, never its predecessor`(
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let reply = await rig.call("dispatch_resume", arguments: Self.resume)
    let id = try #require(Self.task(reply)["taskId"].string)

    #expect(Self.task(reply)["status"] == "working")
    #expect(await eventually { await daemon.notes[id] != nil })
    #expect(await daemon.notes[id]?.watch == .resume)
    #expect(await daemon.notes[id]?.dispatch == MockTaskDaemon.followUp)
    #expect(await daemon.launched.count == 1)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.resume-watches-the-follow-up

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.completes-as-a-wait-answers
  @Test(arguments: Self.calls)
  func `the task completes with what a wait answers, without its follow-ups`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.reckon(.awaitingInput(turn: 2))
    let rig = Self.session(daemon)

    let created = await rig.call(tool, arguments: arguments)
    let id = try #require(Self.task(created)["taskId"].string)
    let finished = await Self.settled(rig, task: id)
    let status = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(MockTaskDaemon.dispatch.value)],
    )

    #expect(finished["status"] == "completed")
    let answer = finished["result"]["structuredContent"]
    #expect(answer["next"] == .null)
    #expect(answer["wait"]["reason"] == "turn_ended")
    #expect(answer == Self.waitedStatus(
      status["result"]["structuredContent"],
      wait: answer["wait"],
    ))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.completes-as-a-wait-answers

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.what-lands-before-the-note-still-ends-the-task
  @Test(arguments: Self.calls, Self.gaps)
  func `what the worker does before the task is noted still completes the task`(
    call: (String, JSON),
    gap: MockTaskDaemon.Gap,
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.inTheGap(gap)
    let rig = Self.session(daemon)

    let created = await rig.call(call.0, arguments: call.1)
    let id = try #require(Self.task(created)["taskId"].string)
    let finished = await Self.settled(rig, task: id)

    #expect(finished["status"] == "completed")
    #expect(finished["result"]["structuredContent"]["wait"]["reason"] == Self.reason(gap))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.what-lands-before-the-note-still-ends-the-task

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.no-tasks-refused
  @Test(arguments: Self.calls)
  func `a client that runs no tasks is refused before anything is delivered or launched`(
    tool: String,
    arguments: JSON,
  ) async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, declaringTasks: false)

    let reply = await rig.call(tool, arguments: arguments)

    #expect(reply["error"]["code"] == -32021)
    #expect(await daemon.asks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.no-tasks-refused

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.refusal-makes-no-task
  @Test(arguments: Self.calls)
  func `a refused reply or resume is answered at once and makes no task`(
    tool: String,
    arguments: JSON,
  ) async {
    let daemon = MockTaskDaemon()
    await daemon.refuseConversation()
    await daemon.refuseLaunch()
    let rig = Self.session(daemon)

    let reply = await rig.call(tool, arguments: arguments)

    #expect(reply["result"]["isError"] == true)
    #expect(Self.task(reply) == .null)
    #expect(await daemon.count("noteTask") == 0)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.refusal-makes-no-task

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.cancel-stops-the-worker
  @Test(arguments: Self.calls)
  func `cancelling the task stops the worker it watches`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let id = try await Self.watching(rig, daemon, tool: tool, arguments: arguments)

    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"] == .null)
    #expect(await daemon.count("stopTask") == 1)
    #expect(await daemon.record.ending?.state == .cancelled)
    #expect(await daemon.notes[id]?.progress == .cancelled)
    #expect(read["result"]["status"] == "cancelled")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.cancel-stops-the-worker

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.refused-stop-keeps-working
  @Test(arguments: Self.calls)
  func `a stop the daemon refuses leaves the task working`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.refuseCancel()
    let rig = Self.session(daemon)
    let id = try await Self.watching(rig, daemon, tool: tool, arguments: arguments)

    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"]["message"].string?.contains("cancel.not_live") == true)
    #expect(await daemon.notes[id]?.progress == .working)
    #expect(read["result"]["status"] == "working")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.refused-stop-keeps-working

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.status-stays-plain
  @Test
  func `dispatch_status stays a plain call`() async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, declaringTasks: false)

    let reply = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(MockTaskDaemon.dispatch.value)],
    )

    #expect(reply["error"] == .null)
    #expect(reply["result"]["structuredContent"]["state"] != .null)
    #expect(Self.task(reply) == .null)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.status-stays-plain
}

private extension AReplyOrResumeRunsAsATaskTests {
  static let replies: [JSON] = [
    ["id": .string(MockTaskDaemon.dispatch.value), "message": "teal", "answers_question": 1],
    ["id": .string(MockTaskDaemon.dispatch.value), "message": "go on", "expected_turn_id": 1],
  ]

  static let resume: JSON = [
    "id": .string(MockTaskDaemon.dispatch.value),
    "task": "Carry on",
    "intent": "Carry on",
    "workspace": .null,
  ]

  static let calls: [(String, JSON)] = [
    ("dispatch_reply", replies[0]),
    ("dispatch_reply", replies[1]),
    ("dispatch_resume", resume),
  ]

  /// The next question, and the end of the turn after the one replied to.
  static let gaps: [MockTaskDaemon.Gap] = [
    .asks(Question(number: 2, text: "and then?")),
    .endsTurn(2),
  ]

  static func reason(_ gap: MockTaskDaemon.Gap) -> JSON {
    switch gap {
    case .asks: "asked_its_caller"
    case .endsTurn: "turn_ended"
    }
  }

  static func session(_ daemon: MockTaskDaemon, declaringTasks: Bool = true) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      throughSDK: true,
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session),
      declaringTasks: declaringTasks,
    )
  }

  /// Calls `tool` and waits until its task is noted.
  static func watching(
    _ rig: ServedSessionRig,
    _ daemon: MockTaskDaemon,
    tool: String,
    arguments: JSON,
  ) async throws -> String {
    let created = await rig.call(tool, arguments: arguments)
    let id = try #require(task(created)["taskId"].string)
    #expect(await eventually { await daemon.count("readTask") >= 1 })
    return id
  }

  /// The task a reply made, wherever the revision puts it; null when none.
  static func task(_ reply: JSON) -> JSON {
    let result = reply["result"]
    if result["task"] != .null {
      return result["task"]
    }
    return result["taskId"] == .null ? .null : result
  }

  /// Polls the task until it reads anything but working.
  static func settled(_ rig: ServedSessionRig, task id: String) async -> JSON {
    _ = await eventually(within: .seconds(10)) {
      await rig.request("tasks/get", params: [
        "taskId": .string(id),
      ])["result"]["status"] != "working"
    }
    return await rig.request("tasks/get", params: ["taskId": .string(id)])["result"]
  }

  /// A status answer as a task's completion carries it: no follow-up, and
  /// the wait's own account beside the fields.
  static func waitedStatus(_ answer: JSON, wait: JSON) -> JSON {
    guard var fields = answer.object else { return answer }
    fields["next"] = nil
    fields["wait"] = wait
    return .object(fields)
  }
}
