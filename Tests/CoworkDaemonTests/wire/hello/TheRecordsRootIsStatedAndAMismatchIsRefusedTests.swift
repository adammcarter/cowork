import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One cowork is one records root. A session expecting a different one is
/// refused BY NAME rather than having its work filed somewhere it will never
/// look for it — a refusal is a sentence somebody can act on, and silence is an
/// afternoon spent looking in the wrong directory.
@Suite("wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused", .timeLimit(.minutes(1)))
struct TheRecordsRootIsStatedAndAMismatchIsRefusedTests {
  // @use-case:wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.a-session-stating-a-root-the-daemon-does-not-serve-is-refused-by-name
  @Test func `a session stating a root the daemon does not serve is refused by name`()
    async throws
  {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()

    try await caller.say(StatedHello.line(serving.stating(expecting: "/some/other/records")))

    let said = try #require(await caller.nextGreeting()).plainWords
    #expect(said.contains("/some/other/records"), "it names the root the session expected")
    #expect(said.contains(DaemonStage.recordsPath), "and the one being served")
    #expect(said.contains("one cowork is one records root"))
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.a-session-stating-a-root-the-daemon-does-not-serve-is-refused-by-name

  // @use-case:wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.the-refusal-carries-an-exit-status-a-shell-can-act-on
  @Test func `the refusal carries an exit status a shell can act on`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()

    let session = await stage.attach(stage.hello(recordsPath: "/elsewhere"))
    await session.greeted()

    #expect(await session.greeting?.exitStatus == 78)
    #expect(await stage.daemon.attachments.liveCount == 0, "and nothing is launched")
    await stage.stop(running)
  }

  // @use-case:end wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.the-refusal-carries-an-exit-status-a-shell-can-act-on

  // @use-case:wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.a-session-stating-the-served-root-is-served
  @Test func `a session stating the served root is served`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()

    try await caller.say(StatedHello.line(serving.stating(expecting: DaemonStage.recordsPath)))

    #expect(try #require(await caller.nextGreeting()).plainWords.contains("serving this session"))
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.a-session-stating-the-served-root-is-served

  // @use-case:wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.a-root-that-is-not-the-same-string-is-not-the-same-root
  @Test(arguments: [
    ("a root differing only by a trailing slash", "/records/"),
    ("an empty root", ""),
    ("a root differing only in case", "/Records"),
  ]) func `a root that is not the same string is not the same root`(
    _ what: String, expecting: String,
  ) async throws {
    let stage = try DaemonStage()
    let running = stage.start()

    let session = await stage.attach(stage.hello(recordsPath: expecting))
    await session.greeted()

    #expect(await session.greeting?.exitStatus == 78, "\(what)")
    await stage.stop(running)
  }
  // @use-case:end wire.hello.the-records-root-is-stated-and-a-mismatch-is-refused#unit-tests.a-root-that-is-not-the-same-string-is-not-the-same-root
}

// MARK: - Helpers

private extension TheRecordsRootIsStatedAndAMismatchIsRefusedTests {
  /// A daemon serving one records root, on a real socket.
  struct Serving {
    let root: TemporaryRoot
    let address: SocketAddress
    let stage: DaemonStage
    let binary: String
    let journal = DaemonJournal()

    init() throws {
      root = try TemporaryRoot()
      address = try SocketAddress(forConfigurationAt: root.configuration)
      binary = root.url.appending(path: "cowork").path(percentEncoded: false)
      try Data("the cowork that is serving".utf8).write(to: URL(filePath: binary))
      stage = try DaemonStage(
        at: root.configuration,
        accepting: SocketAcceptor(
          at: address,
          over: MockJournalledListener(over: UnixListener(), journal: journal),
        ),
        build: ExecutableDigest().build(of: binary),
        executablePath: binary,
      )
    }

    /// A session's end, connected once the daemon has bound its address: on
    /// that event, not on a clock that guesses how long a bind takes.
    func caller() async throws -> Caller {
      await journal.reached(MockJournalledListener.took)
      return try Caller(connectingTo: address)
    }

    func stating(expecting recordsPath: String) -> SessionHello {
      Introduction(
        of: MockStatedProcess(
          environment: ["COWORK_SESSION": "s_elsewhere"], executablePath: binary,
        ),
      ).hello(recordsPath: recordsPath, configurationPath: root.configuration)
    }
  }
}
