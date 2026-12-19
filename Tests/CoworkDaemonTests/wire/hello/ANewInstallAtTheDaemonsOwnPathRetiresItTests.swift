import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The whole point of naming a build by its bytes, proved end to end: a real
/// binary whose bytes have changed, at the daemon's own path, over a real
/// connection. A fix installed at lunchtime used to reach nothing that was
/// already running.
@Suite("wire.hello.a-new-install-at-the-daemons-own-path-retires-it", .timeLimit(.minutes(1)))
struct ANewInstallAtTheDaemonsOwnPathRetiresItTests {
  // @use-case:wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.a-newly-installed-binary-at-the-daemon-s-own-path-retires-it
  @Test func `a newly installed binary at the daemon's own path retires it`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()

    // The install: the same path, different bytes, and so a different build.
    try serving.install("the new cowork")
    try await caller.say(StatedHello.line(serving.stating()))

    let said = try #require(await caller.nextGreeting()).plainWords
    #expect(said.contains("retiring"), "the session is told in plain words")
    // Retired before the session is told: the greeting is the later event.
    #expect(await serving.stage.daemon.attachments.retiring != nil)
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.a-newly-installed-binary-at-the-daemon-s-own-path-retires-it

  // @use-case:wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.the-way-in-is-let-go-at-once-not-when-the-last-worker-finishes
  @Test func `the way in is let go at once, not when the last worker finishes`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()
    try serving.install("the new cowork")
    try await caller.say(StatedHello.line(serving.stating()))
    try #require(await caller.nextGreeting() != nil)

    // Let go before the session was even told it is retiring, so nothing
    // waits on anything: the way in is already gone when the greeting lands.
    #expect(await serving.journal.noted(MockJournalledListener.letGone))
    #expect(
      (try? Caller(connectingTo: serving.address)) == nil,
      "the newly installed build can take the address now",
    )
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.the-way-in-is-let-go-at-once-not-when-the-last-worker-finishes

  // @use-case:wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.a-binary-with-the-same-bytes-at-the-same-path-is-the-same-build
  @Test func `a binary with the same bytes at the same path is the same build`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()

    // No install: the bytes are the ones the daemon is already running.
    try await caller.say(StatedHello.line(serving.stating()))

    let said = try #require(await caller.nextGreeting()).plainWords
    #expect(said.contains("serving this session"))
    #expect(await serving.stage.daemon.attachments.retiring == nil, "and it retires nothing")
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.a-binary-with-the-same-bytes-at-the-same-path-is-the-same-build

  // @use-case:wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.a-new-install-while-workers-are-running-still-retires-and-says-what-is-left
  @Test func `a new install while workers are running still retires, and says what is left`()
    async throws
  {
    let processes = MockProcessTable()
    let serving = try Serving(processes: processes)
    _ = try await MockInheritedWorkers(
      (1 ... 2).map { serving.stage.leftRunning($0) },
      records: serving.stage.records,
      processes: processes,
    )
    let running = serving.stage.start()
    // Adoption is finished before the socket is listened on.
    let caller = try await serving.caller()
    #expect(await serving.stage.daemon.attachments.liveCount == 2)
    try serving.install("the new cowork")

    try await caller.say(StatedHello.line(serving.stating()))

    let said = try #require(await caller.nextGreeting()).plainWords
    #expect(said.contains("finishing 2 dispatches"))
    await serving.stage.stop(running)
  }
  // @use-case:end wire.hello.a-new-install-at-the-daemons-own-path-retires-it#unit-tests.a-new-install-while-workers-are-running-still-retires-and-says-what-is-left
}

// MARK: - Helpers

private extension ANewInstallAtTheDaemonsOwnPathRetiresItTests {
  /// A daemon serving on a real socket, with a real binary at a real path whose
  /// build is the digest of its real bytes.
  struct Serving {
    let root: TemporaryRoot
    let address: SocketAddress
    let stage: DaemonStage
    let binary: String
    let journal = DaemonJournal()

    init(processes: MockProcessTable? = nil) throws {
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
        processes: processes,
      )
    }

    /// A session's end, connected once the daemon has bound its address: on
    /// that event, not on a clock that guesses how long a bind takes.
    func caller() async throws -> Caller {
      await journal.reached(MockJournalledListener.took)
      return try Caller(connectingTo: address)
    }

    /// Somebody installs a different cowork at the same path.
    func install(_ bytes: String) throws {
      try Data(bytes.utf8).write(to: URL(filePath: binary))
    }

    /// What the connecting build says about itself, with its build named from the
    /// bytes actually at its path right now.
    func stating(at path: String? = nil) -> SessionHello {
      Introduction(
        of: MockStatedProcess(
          environment: ["COWORK_SESSION": "s_installer"], executablePath: path ?? binary,
        ),
      ).hello(recordsPath: DaemonStage.recordsPath, configurationPath: root.configuration)
    }
  }
}
