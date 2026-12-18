import CoworkConfig
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.a-launch-runs-as-a-task", .timeLimit(.minutes(1)))
struct ALaunchRunsAsATaskTests {
  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.no-tasks-refused
  @Test
  func `a client that runs no tasks is refused before anything launches`() async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, declaringTasks: false)

    let reply = await rig.call("dispatch_start", arguments: Self.launch)

    #expect(reply["error"]["code"] == -32021)
    #expect(await daemon.asks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.no-tasks-refused

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.task-made
  @Test
  func `a launch answers with a task polled every ten seconds that never expires`() async {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let reply = await rig.call("dispatch_start", arguments: Self.launch)
    let task = Self.task(reply)

    #expect(task["taskId"].string != nil)
    #expect(task["status"] == "working")
    #expect(task["pollIntervalMs"] == 10000)
    #expect(task.object?.keys.contains("ttlMs") == true)
    #expect(task["ttlMs"] == .null)
    await daemon.asked("noteTask", times: 1)
    #expect(await daemon.count("noteTask") == 1)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.task-made

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.refusal-makes-no-task
  @Test
  func `a refused launch is answered at once and makes no task`() async {
    let daemon = MockTaskDaemon()
    await daemon.refuseLaunch()
    let rig = Self.session(daemon)

    let reply = await rig.call("dispatch_start", arguments: Self.launch)

    #expect(reply["result"]["isError"] == true)
    #expect(Self.task(reply) == .null)
    #expect(await daemon.count("noteTask") == 0)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.refusal-makes-no-task

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.completes-as-a-wait-answers
  @Test(arguments: Self.outcomes)
  func `the task completes with what a wait answers, without its follow-ups`(
    outcome: TaskResult,
  ) async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    await daemon.reckon(outcome)
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)
    let status = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(MockTaskDaemon.dispatch.value)],
    )

    #expect(finished["status"] == "completed")
    let answer = finished["result"]["structuredContent"]
    #expect(answer["next"] == .null)
    #expect(answer["wait"]["reason"] != .null)
    #expect(answer == Self.waitedStatus(
      status["result"]["structuredContent"],
      wait: answer["wait"],
    ))
    #expect(finished["result"]["isError"] != true)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.completes-as-a-wait-answers

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.watches-until-something-happens
  @Test
  func `the task works until the dispatch comes to something`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    await daemon.asked("readTask", times: 1)
    let working = await rig.request("tasks/get", params: ["taskId": .string(id)])
    await daemon.reckon(.askedItsCaller(number: 1, text: "Which way?"))
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)

    #expect(working["result"]["status"] == "working")
    #expect(finished["result"]["structuredContent"]["wait"]["reason"] == "asked_its_caller")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.watches-until-something-happens

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.reads-the-note-every-two-seconds
  @Test
  func `the watch reads the note again two seconds after its last read, not sooner`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    _ = try #require(Self.task(created)["taskId"].string)
    await daemon.asked("readTask", times: 1)
    await clock.advance(by: .milliseconds(1999), onceParked: 2)
    let early = clock.sleeping
    clock.advance(by: .milliseconds(1))
    await daemon.asked("readTask", times: 2)

    #expect(early == 2)
    #expect(await daemon.count("readTask") == 2)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.reads-the-note-every-two-seconds

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.worker-tools-stay-plain
  @Test
  func `a worker's own tools stay plain calls`() async {
    let daemon = MockTaskDaemon()
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: childTools(
        daemon: daemon,
        environment: ["COWORK_DISPATCH_ID": MockTaskDaemon.dispatch.value],
      ),
      declaringTasks: false,
    )

    let reply = await rig.call("tell_parent", arguments: ["message": "hello"])

    #expect(reply["error"] == .null)
    #expect(reply["result"]["content"] != .null)
    #expect(Self.task(reply) == .null)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.worker-tools-stay-plain

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.role-launch-is-a-task
  @Test
  func `a role tool's launch runs as a task carrying its role`() async throws {
    let daemon = MockTaskDaemon()
    let (rig, role) = try Self.roleSession(daemon)

    let reply = await rig.call(role, arguments: Self.review)
    let id = try #require(Self.task(reply)["taskId"].string)

    #expect(Self.task(reply)["status"] == "working")
    await daemon.asked("noteTask", times: 1)
    #expect(await daemon.notes[id]?.watch == .launch)
    let launch = try #require(await daemon.launched.first)
    #expect(launch.role?.name == role)
    #expect(launch.invocation.task == "Review the parser")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.role-launch-is-a-task

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.role-no-tasks-refused
  @Test
  func `a client that runs no tasks is refused before a role launches anything`() async throws {
    let daemon = MockTaskDaemon()
    let (rig, role) = try Self.roleSession(daemon, declaringTasks: false)

    let reply = await rig.call(role, arguments: Self.review)

    #expect(reply["error"]["code"] == -32021)
    #expect(await daemon.asks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.role-no-tasks-refused

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#unit-tests.role-refusal-makes-no-task
  @Test
  func `a refused role launch is answered at once and makes no task`() async throws {
    let daemon = MockTaskDaemon()
    await daemon.refuseLaunch()
    let (rig, role) = try Self.roleSession(daemon)

    let reply = await rig.call(role, arguments: Self.review)

    #expect(reply["result"]["isError"] == true)
    #expect(Self.task(reply) == .null)
    #expect(await daemon.count("noteTask") == 0)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#unit-tests.role-refusal-makes-no-task
}

private extension ALaunchRunsAsATaskTests {
  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  static let review: JSON = [
    "backend": "backend", "brief": "the parser", "intent": "Review", "workspace": .null,
  ]

  static let outcomes: [TaskResult] = [
    .ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))),
    .askedItsCaller(number: 2, text: "Which way?"),
    .awaitingInput(turn: 3),
  ]

  static func session(
    _ daemon: MockTaskDaemon,
    declaringTasks: Bool = true,
    clock: ManualClock = ManualClock(),
  ) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: declaringTasks,
      clock: clock,
    )
  }

  /// A session serving one role tool beside the read and write tools, and
  /// that role tool's name.
  static func roleSession(
    _ daemon: MockTaskDaemon,
    declaringTasks: Bool = true,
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
      declaringTasks: declaringTasks,
      clock: clock,
    )
    return (rig, role.toolName)
  }

  /// The task a reply made, wherever the revision puts it; null when none.
  static func task(_ reply: JSON) -> JSON {
    let result = reply["result"]
    if result["task"] != .null {
      return result["task"]
    }
    return result["taskId"] == .null ? .null : result
  }

  /// A status answer as a task's completion carries it: no follow-up, and
  /// the wait's own account beside the fields.
  static func waitedStatus(_ answer: JSON, wait: JSON) -> JSON {
    guard var fields = answer.object else { return answer }
    fields["next"] = nil
    fields["wait"] = wait
    fields["dispatch-id"] = fields["id"]
    return .object(fields)
  }
}
