//: @use-case:daemon.configuration.the_file_is_reread_for_every_session
import Testing
import TestSupport
@testable import CoworkWire

/// A fix installed at lunchtime used to reach nothing that was already running,
/// because a session's server was frozen at whatever the configuration was when
/// that session started. One daemon means one place to fix, and a file read
/// afresh for every session that attaches.
@Suite("daemon.configuration.the_file_is_reread_for_every_session")
struct TheFileIsRereadForEverySessionTests {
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

//: @use-case:end daemon.configuration.the_file_is_reread_for_every_session
