import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Said on the connection that asked, by name. A session running under a
/// snapshot that is not what the file says is a fact it is entitled to, and the
/// silent version of this is somebody editing a file and wondering why nothing
/// changed.
@Suite("daemon.configuration.the-session-is-told-the-file-would-not-load", .timeLimit(.minutes(1)))
struct TheSessionIsToldTheFileWouldNotLoadTests {
  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-note-says-the-word-and-what-is-served-never-the-file
  @Test func `the note says the file would not load and what is served, never which file`()
    async throws
  {
    let stage = try DaemonStage(
      configuration: [.loads(MockScriptedConfiguration.oneRow())],
      afterwards: .willNotLoad("line 3: `cli.c.exec` is not a key cowork knows."),
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    guard case let .serving(notes, _) = await session.greeting else {
      Issue.record("a broken file is a note, not a refusal")
      return
    }
    #expect(notes.count == 1)
    #expect(notes[0].contains("configuration.unloadable"))
    #expect(notes[0].contains("serving the last configuration that loaded"))
    #expect(!notes[0].contains(stage.configurationPath))
    #expect(!notes[0].contains("cli.c.exec"))
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-note-says-the-word-and-what-is-served-never-the-file

  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-file-and-what-is-wrong-go-to-the-daemons-stderr
  @Test func `the file and what is wrong with it go to the daemon's own stderr`() async throws {
    let stage = try DaemonStage(
      configuration: [.loads(MockScriptedConfiguration.oneRow())],
      afterwards: .willNotLoad("line 3: `cli.c.exec` is not a key cowork knows."),
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    let lines = await stage.failures.lines
    #expect(lines.contains {
      $0.hasPrefix("cowork: error configuration.unloadable ")
        && $0.contains(stage.configurationPath) && $0.contains("cli.c.exec")
    })
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-file-and-what-is-wrong-go-to-the-daemons-stderr

  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-session-is-still-served-and-its-work-still-starts
  @Test func `the session is still served, and its work still starts`() async throws {
    let stage = try DaemonStage(
      configuration: [.loads(MockScriptedConfiguration.oneRow())],
      afterwards: .willNotLoad("unreadable"),
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.attachments.liveCount == 1)

    #expect(await session.greeting?.exitStatus == nil, "a note is not a refusal")
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-session-is-still-served-and-its-work-still-starts

  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.a-file-that-loads-earns-no-note-at-all
  @Test func `a file that loads earns no note at all`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    #expect(await session.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }
  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.a-file-that-loads-earns-no-note-at-all
}
