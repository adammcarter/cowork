//: @use-case:daemon.configuration.the_file_is_reread_for_every_session
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A fix installed at lunchtime used to reach nothing that was already running,
/// because a session's server was frozen at whatever the configuration was when
/// that session started. One daemon means one place to fix, and a file read
/// afresh for every session that attaches.
@Suite("daemon.configuration.the_file_is_reread_for_every_session")
struct TheFileIsRereadForEverySessionTests {
  @Test(arguments: ["schema = 9\n", "schema = 9\n[cli.c]\nunknown = true\n"])
  func `the default file reader refuses unknown versions by number alone`(text: String) throws {
    let root = try TemporaryRoot()
    try text.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    let fault = #expect(throws: ConfigurationFault.self) {
      try ConfigurationFile(at: root.configuration).read()
    }
    #expect(fault?.reason == "This file says `schema = 9`, a version this cowork does not know.")
  }

  @Test func `the real reader answers today's file, not the one it read last time`() throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    let reading = ConfigurationFile(at: path)
    try Self.before.write(toFile: path, atomically: true, encoding: .utf8)
    #expect(try Set(reading.read().clis.keys) == ["before"])

    try Self.after.write(toFile: path, atomically: true, encoding: .utf8)

    #expect(try Set(reading.read().clis.keys) == ["after"])
  }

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

  @Test func `an edit between two sessions reaches the second and not the first`() async throws {
    let stage = try DaemonStage(
      configuration: [
        .loads(ScriptedConfiguration.oneRow(named: "before")),
        .loads(ScriptedConfiguration.oneRow(named: "before")),
        .loads(ScriptedConfiguration.oneRow(named: "after")),
      ],
    )
    let running = stage.start()
    let first = await stage.attach(stage.hello(session: "s_one"))
    #expect(await eventually { await first.greeting != nil })
    let second = await stage.attach(stage.hello(session: "s_other"))
    #expect(await eventually { await second.greeting != nil })

    let made = await stage.launchers.made.map { Set($0.0.clis.keys) }
    #expect(made == [["before"], ["after"]])
    await stage.stop(running)
  }

  @Test func `the file is read once at startup and once per attaching session`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })
    #expect(await stage.configuration.reads == 1, "established, once")

    for number in 1 ... 3 {
      let session = await stage.attach(stage.hello(session: "s_\(number)"))
      #expect(await eventually { await session.greeting != nil })
    }

    #expect(await stage.configuration.reads == 4)
    await stage.stop(running)
  }

  @Test func `twenty sessions attaching at once are twenty reads and twenty served`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    var sessions: [MemorySession] = []
    for number in 1 ... 20 {
      await sessions.append(stage.attach(stage.hello(session: "s_\(number)")))
    }

    // Every one of them served — a count of reads is not a count of sessions,
    // and waiting on the reads alone would be waiting on the wrong thing.
    for session in sessions {
      #expect(await eventually { await session.greeting != nil })
      #expect(await session.greeting == .serving(notes: [], resuming: []))
    }
    #expect(await stage.configuration.reads == 21)
    await stage.stop(running)
  }
}

// MARK: - Helpers

private extension TheFileIsRereadForEverySessionTests {
  /// The smallest file that loads and names a row, and the same file edited.
  static let before = """
  schema = 1

  [cli.before]
  executable = "/bin/c"
  args = ["-p", "{task}"]
  task_delivery = "argv"
  output = "raw"
  verdict = "exit_code"
  """

  static let after = before.replacingOccurrences(of: "cli.before", with: "cli.after")
}

//: @use-case:end daemon.configuration.the_file_is_reread_for_every_session
