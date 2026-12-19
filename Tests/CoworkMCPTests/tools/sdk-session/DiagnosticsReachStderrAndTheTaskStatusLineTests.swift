import CoworkContract
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line",
  .timeLimit(.minutes(1)),
)
struct DiagnosticsReachStderrAndTheTaskStatusLineTests {
  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.no-logging
  @Test
  func `the session offers no logging and refuses setLevel as an unknown method`() async {
    let rig = ToolsRig()

    let discovered = await rig.request("server/discover")
    let refused = await rig.request("logging/setLevel", params: ["level": "info"])

    #expect(discovered["result"]["capabilities"]["tools"] != .null)
    #expect(discovered["result"]["capabilities"]["logging"] == .null)
    #expect(refused["error"]["code"] == -32601)
    #expect(!rig.messages.contains { $0["method"] == "notifications/message" })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.no-logging

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.one-line-per-event
  @Test
  func `a watched dispatch's events are each one line on stderr, said once`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    await rig.diagnostics.said("worker.spawned")
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    _ = await rig.settled(task: id, clock: clock, daemon: daemon)

    let lines = await rig.diagnostics.lines
    #expect(await rig.diagnostics.count("worker.spawned") == 1)
    #expect(lines.allSatisfy { $0.hasPrefix("cowork: ") && !$0.contains("\n") })
    #expect(lines.contains("cowork: info worker.spawned dispatch=\(MockTaskDaemon.dispatch.value)"))
    #expect(!lines.contains { $0.contains("Watch me") })
    #expect(!rig.messages.contains { $0["method"] == "notifications/message" })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.one-line-per-event

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.status-line
  @Test
  func `a working task's status line names its dispatch's latest event after its line`(
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let dispatch = "d_…" + MockTaskDaemon.dispatch.value.suffix(4)
    let line = "launch · backend · " + dispatch + " · worker.spawned"

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    let named = await rig.task(id) { $0["statusMessage"].string == line }

    #expect(named["statusMessage"].string == line)
    #expect(await rig.request("tasks/get", params: ["taskId": .string(id)])["result"]["status"]
      == "working")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.status-line

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.status-line-cleared
  @Test
  func `a finished task's status line is cleared before it completes`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    let named = await rig.task(id) {
      $0["statusMessage"].string?.hasSuffix(" · worker.spawned") == true
    }["statusMessage"].string?.hasSuffix(" · worker.spawned") == true
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)

    #expect(named)
    #expect(finished["status"] == "completed")
    #expect(finished["statusMessage"] == .null)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.status-line-cleared

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.a-failure-says-its-detail-on-stderr
  @Test
  func `a wire that breaks mid-call says its detail on one escaped line, never on the task`(
  ) async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon, clock: clock)
    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    await rig.diagnostics.said("worker.spawned")

    await daemon.leave(saying: Self.hostileDetail)
    let refused = await rig.call(
      "dispatch_status",
      arguments: ["id": .string(MockTaskDaemon.dispatch.value)],
    )
    _ = await rig.settled(task: id, clock: clock, daemon: daemon)

    let failures = await rig.diagnostics.lines.filter { $0.contains(" daemon.unreachable") }
    let line = try #require(failures.first)
    #expect(failures.count == 1, "\(failures)")
    #expect(line.hasPrefix("cowork: error daemon.unreachable detail="))
    #expect(line.contains("someone/.cowork/cowork.sock"))
    #expect(line.contains(#"\u{1B}[31m"#) && line.contains(#"\u{202E}"#))
    #expect(!line.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E || $0 == "\n" })
    #expect(line.hasSuffix("…") && line.utf8.count < 1200)
    #expect(refused["result"]["content"][0]["text"] == "fault: daemon.unreachable")
    #expect(!rig.messages.contains { Self.holdsTheDetail($0) }, "\(rig.messages)")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.a-failure-says-its-detail-on-stderr

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.a-refused-introduction-says-its-greeting-on-stderr
  @Test
  func `a session the daemon will not take answers its word and says the greeting on stderr`(
  ) async throws {
    let daemon = MockTaskDaemon()
    await daemon.refuseSession(.refused(message: Self.hostileDetail, status: 78))
    let rig = Self.session(daemon)

    let first = await rig.call("dispatch_list")
    let second = await rig.call("dispatch_list")

    let failures = await rig.diagnostics.lines.filter { $0.contains(" daemon.introduction_failed") }
    let line = try #require(failures.first)
    #expect(failures.count == 1, "\(failures)")
    #expect(line.hasPrefix("cowork: error daemon.introduction_failed detail="))
    #expect(line.contains("someone/.cowork/cowork.sock"))
    #expect(!line.unicodeScalars.contains { $0.value == 0x1B || $0 == "\n" })
    for answer in [first, second] {
      #expect(answer["result"]["content"][0]["text"] == "fault: daemon.introduction_failed")
      #expect(answer["result"]["isError"] == true)
    }
    #expect(!rig.messages.contains { Self.holdsTheDetail($0) })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.a-refused-introduction-says-its-greeting-on-stderr
}

private extension DiagnosticsReachStderrAndTheTaskStatusLineTests {
  /// What the kernel says as a wire breaks: a path, an escape sequence, a
  /// bidi override, a line break, and a length past the line's bound.
  static let hostileDetail = "connect /Users/someone/.cowork/cowork.sock: "
    + "\u{1B}[31mrefused\u{202E}\n" + String(repeating: "x", count: 2000)

  /// Whether `message` carries any part of the hostile detail, raw or escaped.
  static func holdsTheDetail(_ message: JSON) -> Bool {
    let text = (try? message.bytes()).map { String(decoding: $0, as: UTF8.self) } ?? ""
    return text.contains("cowork.sock") || text.contains("xxxxxxxx")
  }

  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  /// A parent session through the SDK.
  static func session(
    _ daemon: MockTaskDaemon,
    clock: ManualClock = ManualClock(),
  ) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    let lines = MemoryDiagnosticLines()
    let failures = SessionFailureLines(lines: lines)
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session, failures: failures)
        + writeTools(daemon: daemon, session: session, clock: clock, failures: failures),
      declaringTasks: true,
      clock: clock,
      diagnostics: lines,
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
