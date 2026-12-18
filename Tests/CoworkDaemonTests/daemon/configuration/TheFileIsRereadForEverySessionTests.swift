import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A fix installed at lunchtime used to reach nothing that was already running,
/// because a session's server was frozen at whatever the configuration was when
/// that session started. One daemon means one place to fix, and a file read
/// afresh for every session that attaches.
@Suite("daemon.configuration.the-file-is-reread-for-every-session", .timeLimit(.minutes(1)))
struct TheFileIsRereadForEverySessionTests {
  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.real-file-edits-reach-new-launch-args-and-fingerprints-without-a-restart
  @Test func `real file edits reach new launch args and fingerprints without a restart`(
  ) async throws {
    let root = try TemporaryRoot()
    let stage = try DaemonStage(at: root.configuration)
    let recordsRoot = root.url.appending(path: "records")
    let records: any RecordStoring = FileRecordStore(root: recordsRoot)
    let output: any OutputStoring = FileOutputStore(root: recordsRoot)
    let before = try Self.prepare(root)
    let daemon = Self.daemon(stage, root: root, recordsRoot: recordsRoot, records: records)
    let running = Task { await daemon.run() }
    var sessions: [MemorySession] = []
    for number in 1 ... 3 {
      let session = MemorySession(saying: stage.hello(
        session: "s_\(number)", at: root.url.path, recordsPath: recordsRoot.path,
      ))
      await stage.acceptor.hand(session)
      await session.greeted()
      sessions.append(session)
      await session.ask(.start(
        stage.request(number, task: "prompt", workspace: root.url.path),
        row: "c",
      ))
      try #require(await Self.settled(number, on: session))
      #expect(try await output.read(.stdout, of: DaemonStage.id(number)).sealed)
      #expect(try await records.read(DaemonStage.id(number))?.state == .succeeded)
      let brief = DenialRule.ahead(of: "prompt")
      let expected = (number == 1 ? "before:" : "after:") + brief
      #expect(try await output.read(.stdout, of: DaemonStage.id(number))
        .bytes == Data(expected.utf8))
      let edit = number == 1 ? before
        .replacingOccurrences(of: "before:%s", with: "after:%s") +
        "\n[roles]\nprojects = [\"\(root.url.path)\"]" : "schema = 9"
      try edit.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    }
    try FileManager.default.removeItem(at: root.url.appending(path: ".cowork/roles"))
    await sessions[0].ask(.start(
      stage.request(4, task: "prompt", workspace: root.url.path),
      row: "c",
    ))
    try #require(await Self.settled(4, on: sessions[0]))
    #expect(try await output.read(.stdout, of: DaemonStage.id(4)).sealed)
    #expect(try await output.read(.stdout, of: DaemonStage.id(4))
      .bytes == Data(("before:" + DenialRule.ahead(of: "prompt")).utf8))
    try await Self.checkSnapshots(sessions, records: records)
    await stage.signals.deliverStop()
    #expect(await running.value == .stopped)
  }

  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.real-file-edits-reach-new-launch-args-and-fingerprints-without-a-restart

  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-default-file-reader-refuses-unknown-versions-by-number-alone
  @Test(arguments: ["schema = 9\n", "schema = 9\n[cli.c]\nunknown = true\n"])
  func `the default file reader refuses unknown versions by number alone`(text: String) throws {
    let root = try TemporaryRoot()
    try text.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    let fault = #expect(throws: ConfigurationFault.self) {
      try ConfigurationFile(at: root.configuration).read()
    }
    #expect(fault?.reason == "This file says `schema = 9`, a version this cowork does not know.")
  }

  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-default-file-reader-refuses-unknown-versions-by-number-alone

  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-real-reader-answers-today-s-file-not-the-one-it-read-last-time
  @Test func `the real reader answers today's file, not the one it read last time`() throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    let reading = ConfigurationFile(at: path)
    try Self.before.write(toFile: path, atomically: true, encoding: .utf8)
    #expect(try Set(reading.read().clis.keys) == ["before"])

    try Self.after.write(toFile: path, atomically: true, encoding: .utf8)

    #expect(try Set(reading.read().clis.keys) == ["after"])
  }

  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-real-reader-answers-today-s-file-not-the-one-it-read-last-time

  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-real-reader-names-the-file-and-what-is-wrong-when-it-will-not-load
  @Test func `the real reader names the file and what is wrong when it will not load`() throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    let reading = ConfigurationFile(at: path)

    // No file at all, then a file that parses but is not a configuration.
    let missing = #expect(throws: ConfigurationFault.self) { try reading.read() }
    #expect(missing?.path == path)
    try "not_a_key = 1\n".write(toFile: path, atomically: true, encoding: .utf8)
    let refused = #expect(throws: ConfigurationFault.self) { try reading.read() }
    #expect(refused?.reason.contains("schema") == true, "\(refused?.reason ?? "")")
  }

  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-real-reader-names-the-file-and-what-is-wrong-when-it-will-not-load

  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.an-edit-between-two-sessions-reaches-the-second-and-not-the-first
  @Test func `an edit between two sessions reaches the second and not the first`() async throws {
    let stage = try DaemonStage(
      configuration: [
        .loads(MockScriptedConfiguration.oneRow(named: "before")),
        .loads(MockScriptedConfiguration.oneRow(named: "before")),
        .loads(MockScriptedConfiguration.oneRow(named: "after")),
      ],
    )
    let running = stage.start()
    let first = await stage.attach(stage.hello(session: "s_one"))
    await first.greeted()
    let second = await stage.attach(stage.hello(session: "s_other"))
    await second.greeted()

    let made = await stage.launchers.made.map { Set($0.0.clis.keys) }
    #expect(made == [["before"], ["after"]])
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.an-edit-between-two-sessions-reaches-the-second-and-not-the-first

  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-file-is-read-once-at-startup-and-once-per-attaching-session
  @Test func `the file is read once at startup and once per attaching session`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    #expect(await stage.configuration.reads == 1, "established, once")

    for number in 1 ... 3 {
      let session = await stage.attach(stage.hello(session: "s_\(number)"))
      await session.greeted()
    }

    #expect(await stage.configuration.reads == 4)
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.the-file-is-read-once-at-startup-and-once-per-attaching-session

  // @use-case:daemon.configuration.the-file-is-reread-for-every-session#unit-tests.twenty-sessions-attaching-at-once-are-twenty-reads-and-twenty-served
  @Test func `twenty sessions attaching at once are twenty reads and twenty served`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    var sessions: [MemorySession] = []
    for number in 1 ... 20 {
      await sessions.append(stage.attach(stage.hello(session: "s_\(number)")))
    }

    // Every one of them served — a count of reads is not a count of sessions,
    // and waiting on the reads alone would be waiting on the wrong thing.
    for session in sessions {
      await session.greeted()
      #expect(await session.greeting == .serving(notes: [], resuming: []))
    }
    #expect(await stage.configuration.reads == 21)
    await stage.stop(running)
  }
  // @use-case:end daemon.configuration.the-file-is-reread-for-every-session#unit-tests.twenty-sessions-attaching-at-once-are-twenty-reads-and-twenty-served
}

// MARK: - Helpers

private extension TheFileIsRereadForEverySessionTests {
  /// True once the daemon has answered a wait on dispatch `number`, which it
  /// does once the record is complete: after the output was sealed.
  static func settled(_ number: Int, on session: MemorySession) async -> Bool {
    let request = "settled-\(number)"
    await session.ask(.wait(
      request: request,
      id: DaemonStage.id(number).value,
      milliseconds: 600_000,
    ))
    return await session.answer(for: request) != nil
  }

  static func checkSnapshots(
    _ sessions: [MemorySession], records: any RecordStoring,
  ) async throws {
    for (index, session) in sessions.enumerated() {
      await session.ask(.sessionRoles(request: "roles"))
      guard case let .sessionRoles(snapshot) = await session.answer(for: "roles")?.result else {
        Issue.record("session roles did not come from the accepted configuration")
        continue
      }
      #expect(snapshot.roles.map(\.toolName) == (index == 0 ? [] : ["project_role_review"]))
    }
    let first = try #require(try await records.read(DaemonStage.id(1))?.launchFacts?
      .backendFingerprint)
    let second = try #require(try await records.read(DaemonStage.id(2))?.launchFacts?
      .backendFingerprint)
    #expect(first != second)
    #expect(try await records.read(DaemonStage.id(3))?.launchFacts?.backendFingerprint == second)
    #expect(try await records.read(DaemonStage.id(4))?.launchFacts?.backendFingerprint == first)
    guard case let .serving(notes, _) = await sessions[2].greeting else {
      Issue.record("broken edit did not serve last good")
      return
    }
    #expect(notes.contains { $0.contains("last configuration that loaded") })
  }

  static func prepare(_ root: TemporaryRoot) throws -> String {
    let roleDirectory = root.url.appending(path: ".cowork/roles")
    try FileManager.default.createDirectory(at: roleDirectory, withIntermediateDirectories: true)
    try "name = \"review\"\ndescription = \"Review\"\n---\nReview the code".write(
      to: roleDirectory.appending(path: "review.role"), atomically: true, encoding: .utf8,
    )
    let before = Self.before.replacingOccurrences(of: "cli.before", with: "cli.c")
      .replacingOccurrences(of: "[\"-p\", \"{task}\"]", with: "[\"before:%s\", \"{task}\"]")
      + "\n[profile.selected]\ncli = [\"c\"]"
    try "profiles = [\"selected\"]".write(
      to: root.url.appending(path: "cowork.toml"), atomically: true, encoding: .utf8,
    )
    try before.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    _ = try ConfigurationFile(at: root.configuration).read()
    return before
  }

  static func daemon(
    _ stage: DaemonStage,
    root: TemporaryRoot,
    recordsRoot: URL,
    records: any RecordStoring,
  ) -> Daemon {
    Daemon(
      configurationPath: root.configuration,
      recordsPath: recordsRoot.path,
      build: DaemonStage.build,
      executablePath: DaemonStage.ownPath,
      locking: stage.lock,
      detaching: stage.detacher,
      signals: stage.signals,
      accepting: stage.acceptor,
      configuration: ConfigurationFile(at: root.configuration),
      records: records,
      credentialFile: CredentialFile(besides: root.configuration),
      clock: stage.clock,
      failures: MemoryFailureReporter(),
      // A printf-shaped row: what it prints is what the configuration said.
      spawner: MockPrintingSpawner(),
    )
  }

  /// The smallest file that loads and names a row, and the same file edited.
  static let before = """
  schema = 1

  [cli.before]
  approval = "auto"
  executable = "/bin/c"
  args = ["-p", "{task}"]
  task_delivery = "argv"
  output = "raw"
  verdict = "exit_code"
  """

  static let after = before.replacingOccurrences(of: "cli.before", with: "cli.after")
}
