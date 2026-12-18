import CoworkConfig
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
  func `a working task's status line names its dispatch's latest event`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(Self.task(created)["taskId"].string)
    let named = await rig.task(id) { $0["statusMessage"] == "worker.spawned" }

    #expect(named["statusMessage"] == "worker.spawned")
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
    let named = await eventually {
      await rig.request("tasks/get", params: ["taskId": .string(id)])["result"]["statusMessage"]
        == "worker.spawned"
    }
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)

    #expect(named)
    #expect(finished["status"] == "completed")
    #expect(finished["statusMessage"] == .null)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.status-line-cleared

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.hostile-role-name
  @Test
  func `a hostile role file name is escaped and bounded on one line`() async throws {
    let directory = try TemporaryRoot()
    try Self.refusedRoles(Self.hostileNames, in: directory.url)
    let snapshot = RoleFiles().read(directory: directory.url.path, project: true)
    let daemon = MockTaskDaemon()
    await daemon.stageRoles(snapshot)
    let rig = Self.session(daemon, refusing: snapshot.warnings)

    await rig.diagnostics.said("role.refused", times: 2)
    _ = await rig.call("dispatch_start", arguments: Self.launch)
    await rig.diagnostics.said("worker.spawned")

    let refusals = await rig.diagnostics.lines
      .filter { $0.hasPrefix("cowork: warning role.refused ") }
    #expect(refusals.count == 2)
    for line in refusals {
      #expect(!line.unicodeScalars
        .contains { $0.value == 0x1B || $0.value == 0x202E || $0 == "\n" })
      #expect(line.utf8.count < 700)
    }
    #expect(refusals.contains { $0.contains(#"\u{1B}[31m"#) && $0.contains(#"\u{202E}"#) })
    #expect(refusals.contains { $0.contains(#"\\x"#) && $0.contains(#"\u{A}"#) })
    #expect(refusals.contains { $0.contains("…[truncated]") })
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.hostile-role-name

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.no-path
  @Test
  func `a refused role is named by its file, never by its path`() async throws {
    let directory = try TemporaryRoot()
    let role = directory.url.appending(path: "open.role")
    try Data("not a role".utf8).write(to: role)
    try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: role.path)
    let snapshot = RoleFiles().read(directory: directory.url.path, project: false)
    let daemon = MockTaskDaemon()
    await daemon.stageRoles(snapshot)
    let rig = Self.session(daemon, refusing: snapshot.warnings)

    await rig.diagnostics.said("role.refused")
    _ = await rig.call("dispatch_start", arguments: Self.launch)
    await rig.diagnostics.said("worker.spawned")
    #expect(await rig.diagnostics.count("role.refused") == 1)

    let refusal = try #require(await rig.diagnostics.lines.first { $0.contains(" role.refused ") })
    #expect(refusal.contains("open.role"))
    #expect(refusal.contains("role.writable-by-another"))
    #expect(!refusal.contains(directory.url.path), "\(refusal)")
    await rig.close()
  }

  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.no-path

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

  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.real-process
  @Test
  func `in its own process each event word appears exactly once on stderr`() async throws {
    let directory = try TemporaryRoot()
    try Self.refusedRoles(Self.hostileNames.prefix(1), in: directory.url)

    let run = try await Self.probe(roles: directory.url)

    for word in Self.words {
      #expect(run.events(word) == 1, "\(word) in \(run.stderr)")
    }
    #expect(!run.stderr.contains("PRIVATE-"))
    #expect(!run.stdout.contains("notifications/message"))
    #expect(run.exit == 0)
  }
  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.real-process
}

private extension DiagnosticsReachStderrAndTheTaskStatusLineTests {
  static let words = [
    "configuration.loaded", "role.refused", "worker.spawned",
    "worker.reaped", "bound.expired", "settlement.faulted",
  ]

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

  /// Two role file names: one carrying an escape sequence and a bidi
  /// override, one with a backslash, a line break, and a length past the echo
  /// bound.
  static let hostileNames = [
    "evil\u{1B}[31m\u{202E}.role",
    "slash\\x\n" + String(repeating: "n", count: 240) + ".role",
  ]

  /// A role file the session refuses under each of `names`.
  static func refusedRoles(
    _ names: some Sequence<String>,
    in directory: URL,
  ) throws {
    for name in names {
      try Data("not a role".utf8).write(to: directory.appending(path: name))
    }
  }

  /// A parent session through the SDK; `refusing` is what it read and
  /// refused among its role files at startup.
  static func session(
    _ daemon: MockTaskDaemon,
    refusing refused: [String]? = nil,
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
      refusedRoles: refused,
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

  struct Run {
    let stdout: String
    let stderr: String
    let exit: Int32

    /// How many stderr lines carry `word` as their event word.
    func events(_ word: String) -> Int {
      stderr.split(separator: "\n").count {
        $0.split(separator: " ").dropFirst(2).first.map(String.init) == word
      }
    }
  }

  /// The SDK session in its own process on real stdio: one task run to its
  /// end, then stdin closed, and stderr read to its end.
  static func probe(roles: URL) async throws -> Run {
    let path = try #require(PackageRoot.product("MCPProbe"), "MCPProbe must be built")
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.environment = ["COWORK_PROBE_ROLES": roles.path]
    let input = Pipe()
    let output = Pipe()
    let errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    // A probe that never says what it should is stopped, so its pipes close
    // and every read below ends.
    let watchdog = Task {
      try? await Task.sleep(for: .seconds(15))
      if process.isRunning {
        process.terminate()
      }
    }
    defer { watchdog.cancel() }

    var params: [String: JSON] = ["name": "probe_watch", "arguments": [:]]
    params["_meta"] = .object(ServedSessionRig.taskMeta)
    let call: JSON = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": .object(params)]
    try input.fileHandleForWriting.write(contentsOf: call.bytes() + [10])

    var said = ""
    for try await line in errors.fileHandleForReading.bytes.lines {
      said += line + "\n"
      if line.contains(" worker.reaped ") {
        break
      }
    }
    try input.fileHandleForWriting.close()
    let rest = try errors.fileHandleForReading.readToEnd() ?? Data()
    let stdout = try output.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return Run(
      stdout: String(decoding: stdout, as: UTF8.self),
      stderr: said + String(decoding: rest, as: UTF8.self),
      exit: process.terminationStatus,
    )
  }
}
