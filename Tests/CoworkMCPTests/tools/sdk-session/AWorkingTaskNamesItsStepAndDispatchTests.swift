import CoworkContract
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.a-working-task-names-its-step-and-dispatch",
  .timeLimit(.minutes(1)),
)
struct AWorkingTaskNamesItsStepAndDispatchTests {
  // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.names-the-step-and-dispatch
  @Test(arguments: Self.steps)
  func `a working task's status line names its step and its dispatch before any event`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let line = try #require(Self.lines[tool])
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let created = await rig.call(tool, arguments: arguments)
    let id = try #require(Self.task(created)["taskId"].string)
    let named = await rig.task(id) { $0["statusMessage"].string != nil }

    let message = try #require(named["statusMessage"].string)
    #expect(message == line || message.hasPrefix(line + " · "), "\(message)")
    #expect(!message.contains("Watch me") && !message.contains("Carry on"))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.names-the-step-and-dispatch

  // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.an-event-follows-the-line
  @Test
  func `an event about the dispatch follows the readable line, never replaces it`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    let line = Self.launchLine + " · worker.spawned"
    let named = await rig.task(id) { $0["statusMessage"].string == line }

    #expect(named["statusMessage"].string == line)
    #expect(named["status"] == "working")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.an-event-follows-the-line

  // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.cleared-once-the-watch-ends
  @Test
  func `a finished task shows neither its step nor its last event`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    _ = await rig.task(id) { $0["statusMessage"].string?.hasPrefix(Self.launchLine) == true }
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)

    #expect(finished["status"] == "completed")
    #expect(finished["statusMessage"] == .null)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.cleared-once-the-watch-ends

  // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.short-and-one-line
  @Test(arguments: Self.hostileBackends)
  func `a long or hostile backend leaves the line short, escaped and on one line`(
    backend: String,
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let arguments: JSON = [
      "backend": .string(backend), "task": "Watch me", "intent": "Watch me", "workspace": .null,
    ]

    let created = await rig.call("dispatch_start", arguments: arguments)
    let id = try #require(Self.task(created)["taskId"].string)
    let named = await rig.task(id) { $0["statusMessage"].string != nil }

    let message = try #require(named["statusMessage"].string)
    let line = try #require(message.components(separatedBy: " · d_…").first)
    #expect(message.hasPrefix("launch · "))
    #expect(line.count + " · d_…".count + 4 <= 34, "\(message)")
    #expect(line.hasSuffix("…"), "\(message)")
    #expect(message.count <= 72, "\(message)")
    #expect(!message.unicodeScalars.contains {
      $0.value == 0x1B || $0.value == 0x202E || $0 == "\n"
    })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.short-and-one-line

  // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.cancel-drops-the-line
  @Test
  func `a task cancelled by tasks cancel ends on the SDK's word, never its working line`(
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    _ = await rig.task(id) { $0["statusMessage"].string?.hasPrefix(Self.launchLine) == true }
    let cancelled = await rig.request("tasks/cancel", params: ["taskId": .string(id)])
    let read = await rig.request("tasks/get", params: ["taskId": .string(id)])

    #expect(cancelled["error"] == .null)
    #expect(read["result"]["status"] == "cancelled")
    #expect(read["result"]["statusMessage"] == "The task was cancelled")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#unit-tests.cancel-drops-the-line
}

private extension AWorkingTaskNamesItsStepAndDispatchTests {
  static let launch: JSON = [
    "backend": "opencode/local-large", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  static let resume: JSON = [
    "id": .string(MockTaskDaemon.dispatch.value),
    "task": "Carry on",
    "intent": "Carry on",
    "workspace": .null,
  ]

  static let reply: JSON = [
    "id": .string(MockTaskDaemon.dispatch.value), "message": "teal", "answers_question": 1,
  ]

  /// A dispatch as a line names it: `d_…` and its last four characters.
  static func short(_ id: DispatchID) -> String {
    "d_…" + id.value.suffix(4)
  }

  static var launchLine: String {
    "launch · opencode/local… · " + short(MockTaskDaemon.dispatch)
  }

  static let steps: [(String, JSON)] = [
    ("dispatch_start", launch),
    ("dispatch_reply", reply),
    ("dispatch_resume", resume),
  ]

  /// The readable line each step's task carries.
  static var lines: [String: String] {
    [
      "dispatch_start": launchLine,
      "dispatch_reply": "reply to " + short(MockTaskDaemon.dispatch),
      "dispatch_resume": "resume of " + short(MockTaskDaemon.dispatch) + " → "
        + short(MockTaskDaemon.followUp),
    ]
  }

  static let hostileBackends = [
    String(repeating: "b", count: 300),
    "evil\u{1B}[31m\u{202E}/model\nnext-line-and-more",
    "opencode/ünïcødé-módel-name",
  ]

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

  static func task(_ reply: JSON) -> JSON {
    let result = reply["result"]
    if result["task"] != .null {
      return result["task"]
    }
    return result["taskId"] == .null ? .null : result
  }
}
