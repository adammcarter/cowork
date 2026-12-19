import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A file being edited is not a reason to take a daemon down, and it is not a
/// reason to replace a snapshot six sessions are running under either. A daemon
/// that swapped its snapshot for a broken file, or died of one, would take
/// every attached session's backends away over an edit somebody is halfway
/// through typing.
@Suite(
  "daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing",
  .timeLimit(.minutes(1)),
)
struct AFileThatWillNotLoadLeavesTheLastGoodStandingTests {
  // @use-case:daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing#unit-tests.a-session-attaching-while-the-file-is-broken-is-served-under-the-last-good-one
  @Test func `a session attaching while the file is broken is served under the last good one`()
    async throws
  {
    let stage = try DaemonStage(
      configuration: [
        .loads(MockScriptedConfiguration.oneRow(named: "good")),
        .willNotLoad("line 3: `cli.c.exec` is not a key cowork knows."),
        .loads(MockScriptedConfiguration.oneRow(named: "fixed")),
      ],
    )
    let running = stage.start()

    let broken = await stage.attach(stage.hello(session: "s_one"))
    await broken.greeted()
    let fixed = await stage.attach(stage.hello(session: "s_other"))
    await fixed.greeted()

    let made = await stage.launchers.made.map { Set($0.0.clis.keys) }
    #expect(made == [["good"], ["fixed"]], "the last good one, then today's again")
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing#unit-tests.a-session-attaching-while-the-file-is-broken-is-served-under-the-last-good-one

  // @use-case:daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing#unit-tests.the-daemon-goes-on-serving-a-file-that-will-not-load
  @Test func `the daemon goes on serving a file that will not load`() async throws {
    let stage = try DaemonStage(
      configuration: [.loads(MockScriptedConfiguration.oneRow())],
      afterwards: .willNotLoad("line 3: unreadable"),
    )
    let (running, departed) = stage.startWatched()

    for number in 1 ... 3 {
      let session = await stage.attach(stage.hello(session: "s_\(number)"))
      await session.greeted()
      guard case .serving = await session.greeting else {
        Issue.record("a broken file must not stop a session being served")
        return
      }
    }
    #expect(await departed.hasGone == false)
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing#unit-tests.the-daemon-goes-on-serving-a-file-that-will-not-load

  // @use-case:daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing#unit-tests.a-file-that-will-not-load-when-the-daemon-starts-stops-it-in-words
  @Test func `a file that will not load when the daemon starts stops it, in words`() async throws {
    let stage = try DaemonStage(afterwards: .willNotLoad("line 1: `schema` is missing."))

    let departure = await stage.daemon.run()

    guard case let .refused(message, status) = departure else {
      Issue.record("a daemon with nothing good to serve must not serve: \(departure)")
      return
    }
    #expect(message.hasPrefix("cowork: error configuration.unloadable detail="))
    #expect(message.contains("`schema` is missing."))
    #expect(message.contains(stage.configurationPath))
    #expect(status == 78)
    #expect(await stage.journal.noted("accept") == false)
  }
  // @use-case:end daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing#unit-tests.a-file-that-will-not-load-when-the-daemon-starts-stops-it-in-words
}
