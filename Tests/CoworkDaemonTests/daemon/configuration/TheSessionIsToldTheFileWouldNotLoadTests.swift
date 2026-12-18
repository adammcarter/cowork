import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Said on the connection that asked, by name. A session running under a
/// snapshot that is not what the file says is a fact it is entitled to, and the
/// silent version of this is somebody editing a file and wondering why nothing
/// changed.
@Suite("daemon.configuration.the-session-is-told-the-file-would-not-load")
struct TheSessionIsToldTheFileWouldNotLoadTests {
  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-note-names-the-file-what-is-wrong-and-what-is-being-served-instead
  @Test func `the note names the file, what is wrong, and what is being served instead`()
    async throws
  {
    let stage = try DaemonStage(
      configuration: [.loads(MockScriptedConfiguration.oneRow())],
      afterwards: .willNotLoad("line 3: `cli.c.exec` is not a key cowork knows."),
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })

    guard case let .serving(notes, _) = await session.greeting else {
      Issue.record("a broken file is a note, not a refusal")
      return
    }
    #expect(notes.count == 1)
    #expect(notes[0].contains(stage.configurationPath))
    #expect(notes[0].contains("`cli.c.exec` is not a key cowork knows."))
    #expect(notes[0].contains("serving the last configuration that loaded"))
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-note-names-the-file-what-is-wrong-and-what-is-being-served-instead

  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-session-is-still-served-and-its-work-still-starts
  @Test func `the session is still served, and its work still starts`() async throws {
    let stage = try DaemonStage(
      configuration: [.loads(MockScriptedConfiguration.oneRow())],
      afterwards: .willNotLoad("unreadable"),
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })

    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })

    #expect(await session.greeting?.exitStatus == nil, "a note is not a refusal")
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.the-session-is-still-served-and-its-work-still-starts

  // @use-case:daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.a-file-that-loads-earns-no-note-at-all
  @Test func `a file that loads earns no note at all`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })

    #expect(await session.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }
  // @use-case:end daemon.configuration.the-session-is-told-the-file-would-not-load#unit-tests.a-file-that-loads-earns-no-note-at-all
}
