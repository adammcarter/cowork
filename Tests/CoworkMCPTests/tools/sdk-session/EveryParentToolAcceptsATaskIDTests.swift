import CoworkConfig
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.every-parent-tool-accepts-a-task-id", .timeLimit(.minutes(1)))
struct EveryParentToolAcceptsATaskIDTests {
  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.reads-name-the-dispatch
  @Test(arguments: Self.reads)
  func `a read through a task id answers the dispatch its task watches`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = try await Self.daemonKeepingTheNote()
    let rig = Self.session(daemon)

    let answer = await rig.call(tool, arguments: arguments)

    #expect(answer["error"] == .null)
    #expect(answer["result"]["isError"] != true)
    #expect(await daemon.asks.first == "readTask")
    #expect(await daemon.addressed.first == MockTaskDaemon.dispatch.value)
    #expect(await daemon.addressed.allSatisfy { $0 == MockTaskDaemon.dispatch.value })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.reads-name-the-dispatch

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.answer-names-the-dispatch
  @Test
  func `a status through a task id names the dispatch id`() async throws {
    let daemon = try await Self.daemonKeepingTheNote()
    let rig = Self.session(daemon)

    let answer = await rig.call("dispatch_status", arguments: ["id": .string(Self.taskID)])

    #expect(answer["result"]["structuredContent"]["id"] == .string(MockTaskDaemon.dispatch.value))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.answer-names-the-dispatch

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.writes-reach-the-dispatch
  @Test(arguments: Self.writes)
  func `a write through a task id reaches the dispatch its task watches`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = try await Self.daemonKeepingTheNote()
    let rig = Self.session(daemon)

    let answer = await rig.call(tool, arguments: arguments)

    #expect(answer["error"] == .null)
    #expect(answer["result"]["isError"] != true)
    #expect(await daemon.asks.first == "readTask")
    #expect(await daemon.addressed.first == MockTaskDaemon.dispatch.value)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.writes-reach-the-dispatch

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.task-id-resolves-at-once
  @Test(arguments: Self.launches)
  func `a status by a task id asked the moment the id arrives answers the dispatch`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.holdNotes()
    let (rig, role) = try Self.sessionServingARole(daemon)
    let launch: JSON = "launch"

    rig.send(tool == Self.role ? role : tool, id: launch, arguments: arguments)
    #expect(await daemon.until { $0.isHoldingANote })
    // A ping sent now is read, answered and written after the launch was
    // admitted: a task id that went out without its note would be on the wire
    // by the time the ping's answer is.
    _ = await rig.request("ping")
    let wentOutUnnoted = rig.messages.contains { $0["id"] == launch }
    if !wentOutUnnoted {
      await daemon.releaseNotes()
    }
    let created = await rig.response(id: launch)
    let task = created["result"]["task"] == .null ? created["result"] : created["result"]["task"]
    let id = try #require(task["taskId"].string)
    let status = await rig.call("dispatch_status", arguments: ["id": .string(id)])
    await daemon.releaseNotes()

    #expect(!wentOutUnnoted)
    #expect(status["result"]["isError"] != true)
    #expect(status["result"]["content"][0]["text"] != "refused: task.unknown")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.task-id-resolves-at-once

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.reply-and-resume-run-as-tasks
  @Test(arguments: Self.watching)
  func `a reply or resume through a task id runs as a task`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let daemon = try await Self.daemonKeepingTheNote()
    let rig = Self.session(daemon)

    let answer = await rig.call(tool, arguments: arguments)
    let task = answer["result"]["task"] == .null ? answer["result"] : answer["result"]["task"]
    let id = try #require(task["taskId"].string)

    #expect(id != Self.taskID)
    await daemon.asked("noteTask", times: 1)
    #expect(await daemon.notes[id] != nil)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.reply-and-resume-run-as-tasks

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.transcript-by-task-id
  @Test
  func `a transcript addressed by a task id reads the dispatch its task watches`() async throws {
    let daemon = try await Self.daemonKeepingTheNote()
    let rig = Self.session(daemon)

    let read = await rig.request("resources/read", params: [
      "uri": .string("cowork://dispatch/" + Self.taskID + "/stdout"),
    ])

    #expect(read["error"] == .null)
    #expect(read["result"]["contents"][1]["text"] == "said")
    #expect(await daemon.addressed == [MockTaskDaemon.dispatch.value])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.transcript-by-task-id

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.schemas-say-so
  @Test
  func `each id argument and the transcript template say a task id is accepted`() async throws {
    let rig = Self.session(MockTaskDaemon())

    let tools = try #require(await rig.request("tools/list")["result"]["tools"].array)
    let templates = await rig.request("resources/templates/list")["result"]["resourceTemplates"]
    let described = tools.filter { $0["inputSchema"]["properties"]["id"] != .null }

    #expect(Set(described.compactMap { $0["name"].string }) == Self.addressing)
    for tool in described {
      let words = tool["inputSchema"]["properties"]["id"]["description"].string ?? ""
      #expect(words.contains("task id"), "\(tool["name"])")
    }
    #expect(templates[0]["description"].string?.contains("task id") == true)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.schemas-say-so

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.unknown-task-refused-by-name
  @Test(arguments: Self.unknown)
  func `an unknown task id is refused by name and nothing else is asked`(
    tool: String,
    arguments: JSON,
  ) async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let answer = await rig.call(tool, arguments: arguments)

    #expect(answer["result"]["isError"] == true)
    #expect(answer["result"]["content"][0]["text"] == "refused: task.unknown")
    #expect(await daemon.asks == ["readTask"])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.unknown-task-refused-by-name

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.unknown-transcript-refused-by-name
  @Test
  func `an unknown task's transcript is refused by name`() async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let read = await rig.request("resources/read", params: [
      "uri": .string("cowork://dispatch/" + Self.taskID + "/stdout"),
    ])

    #expect(read["error"]["code"] == -32002)
    #expect(read["error"]["message"] == "task.unknown")
    #expect(await daemon.asks == ["readTask"])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.unknown-transcript-refused-by-name

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.daemon-lost-is-a-fault
  @Test
  func `a note that cannot be read for want of a daemon is a fault and nothing runs`() async {
    let daemon = MockTaskDaemon()
    await daemon.leave()
    let rig = Self.session(daemon)

    let answer = await rig.call("dispatch_cancel", arguments: ["id": .string(Self.taskID)])

    #expect(answer["result"]["isError"] == true)
    #expect(answer["result"]["content"][0]["text"].string?.hasPrefix("fault: ") == true)
    #expect(await daemon.asks == ["readTask"])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.daemon-lost-is-a-fault

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.cancel-keeps-ownership
  @Test
  func `dispatch_cancel through a task id still refuses a dispatch this session does not own`(
  ) async throws {
    let daemon = try await Self.daemonKeepingTheNote()
    await daemon.disown()
    let rig = Self.session(daemon)

    let answer = await rig.call("dispatch_cancel", arguments: ["id": .string(Self.taskID)])

    #expect(answer["result"]["isError"] == true)
    #expect(answer["result"]["content"][0]["text"].string?.contains("cancel.not_owned") == true)
    #expect(await daemon.record.ending == nil)
    #expect(await daemon.count("stopTask") == 0)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#unit-tests.cancel-keeps-ownership
}

private extension EveryParentToolAcceptsATaskIDTests {
  static let taskID = "c2Vzc2lvbi10YXNrLW9uZQ"
  static let named: JSON = .string(taskID)

  static let addressing: Set<String> = [
    "dispatch_status", "dispatch_list", "dispatch_output", "dispatch_reply", "dispatch_resume",
    "dispatch_finish", "dispatch_cancel",
  ]

  static let reads: [(String, JSON)] = [
    ("dispatch_status", ["id": named]),
    ("dispatch_output", ["id": named, "source": "stdout", "view": "text"]),
    ("dispatch_list", ["scope": "session", "id": named]),
  ]

  static let writes: [(String, JSON)] = [
    ("dispatch_finish", ["id": named, "expected_turn_id": 1]),
    ("dispatch_cancel", ["id": named]),
  ] + watching

  static let watching: [(String, JSON)] = [
    ("dispatch_reply", ["id": named, "message": "go on", "expected_turn_id": 1]),
    ("dispatch_reply", ["id": named, "message": "teal", "answers_question": 1]),
    ("dispatch_resume", [
      "id": named, "task": "Carry on", "intent": "Carry on", "workspace": .null,
    ]),
  ]

  /// Stands for the session's one role tool, whatever it is called.
  static let role = "role"

  /// Every tool that runs as a task, each naming its dispatch by its id.
  static let launches: [(String, JSON)] = [
    ("dispatch_start", [
      "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
    ]),
    ("dispatch_reply", [
      "id": .string(MockTaskDaemon.dispatch.value), "message": "go on", "expected_turn_id": 1,
    ]),
    ("dispatch_reply", [
      "id": .string(MockTaskDaemon.dispatch.value), "message": "teal", "answers_question": 1,
    ]),
    ("dispatch_resume", [
      "id": .string(MockTaskDaemon.dispatch.value),
      "task": "Carry on",
      "intent": "Carry on",
      "workspace": .null,
    ]),
    (role, ["backend": "backend", "brief": "the parser", "intent": "Review", "workspace": .null]),
  ]

  static var unknown: [(String, JSON)] {
    reads + writes
  }

  static func daemonKeepingTheNote() async throws -> MockTaskDaemon {
    let daemon = MockTaskDaemon()
    try await daemon.keep(TaskNote(
      task: #require(TaskID(taskID)),
      dispatch: MockTaskDaemon.dispatch,
      watch: .launch,
      session: ToolsRig.hello.origin.session,
      createdAt: Date(timeIntervalSince1970: 1000),
    ))
    return daemon
  }

  /// A session serving one role tool beside the read and write tools, and
  /// that role tool's name.
  static func sessionServingARole(
    _ daemon: MockTaskDaemon,
    clock: ManualClock = ManualClock(),
  ) throws -> (ServedSessionRig, String) {
    let role = try RoleTemplate.parse("""
    name = "review"
    description = "Review code"
    [[slot]]
    name = "brief"
    description = "What to review"
    ---
    Review {brief}
    """, project: false)
    let session = ToolsRig.hello.origin.session
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock)
        + roleTools([role], daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
    return (rig, role.toolName)
  }

  static func session(
    _ daemon: MockTaskDaemon,
    clock: ManualClock = ManualClock(),
  ) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
  }
}
