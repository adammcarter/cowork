import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Only ONE different build is a new install: the one now sitting at this
/// daemon's own path. Measured 2026-09-03 on the build this replaces: two debug
/// builds run from worktrees against the machine's configuration retired the
/// installed daemon under three hour-long workers, and every other session on
/// the machine waited behind them.
@Suite("wire.hello.a-stray-build-somewhere-else-does-not-retire-it", .timeLimit(.minutes(1)))
struct AStrayBuildSomewhereElseDoesNotRetireItTests {
  // @use-case:wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.a-build-in-a-worktree-is-refused-by-name-and-retires-nothing
  @Test func `a build in a worktree is refused by name and retires nothing`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()
    let stray = try serving.buildSomewhereElse(named: "worktree-cowork")

    try await caller.say(StatedHello.line(serving.stating(at: stray)))

    let said = try #require(await caller.nextGreeting()).plainWords
    #expect(said.contains(stray), "the refusal names the stray's path")
    #expect(!said.contains(serving.binary), "the serving pathname is not disclosed")
    #expect(await serving.stage.daemon.attachments.retiring == nil, "nothing is retired")
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.a-build-in-a-worktree-is-refused-by-name-and-retires-nothing

  // @use-case:wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.everybody-else-is-still-served-afterwards
  @Test func `everybody else is still served afterwards`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let stray = try serving.buildSomewhereElse(named: "worktree-cowork")
    let first = try await serving.caller()
    try await first.say(StatedHello.line(serving.stating(at: stray)))
    _ = await first.nextGreeting()

    let ordinary = try await serving.caller()
    try await ordinary.say(StatedHello.line(serving.stating()))

    #expect(try #require(await ordinary.nextGreeting()).plainWords
      .contains("serving this session"))
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.everybody-else-is-still-served-afterwards

  // @use-case:wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.two-strays-in-a-row-cost-the-daemon-nothing
  @Test func `two strays in a row cost the daemon nothing`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    _ = try await serving.caller()

    for name in ["one-worktree", "another-worktree"] {
      let stray = try serving.buildSomewhereElse(named: name)
      let caller = try Caller(connectingTo: serving.address)
      try await caller.say(StatedHello.line(serving.stating(at: stray)))
      #expect(try #require(await caller.nextGreeting()).plainWords.contains(stray))
    }

    #expect(await serving.stage.daemon.attachments.retiring == nil)
    await serving.stage.stop(running)
  }

  // @use-case:end wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.two-strays-in-a-row-cost-the-daemon-nothing

  // @use-case:wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.a-build-that-will-not-say-where-it-lives-is-a-stray-too
  @Test func `a build that will not say where it lives is a stray too`() async throws {
    let serving = try Serving()
    let running = serving.stage.start()
    let caller = try await serving.caller()
    let unknown = serving.stating()

    try await caller.say(StatedHello.line(SessionHello(
      processID: unknown.processID,
      workingDirectory: unknown.workingDirectory,
      environment: unknown.environment,
      recordsPath: unknown.recordsPath,
      configurationPath: unknown.configurationPath,
      build: "sha-from-nowhere",
      executablePath: nil,
    )))

    #expect(try #require(await caller.nextGreeting()).plainWords.contains("an unknown path"))
    #expect(await serving.stage.daemon.attachments.retiring == nil)
    await serving.stage.stop(running)
  }
  // @use-case:end wire.hello.a-stray-build-somewhere-else-does-not-retire-it#unit-tests.a-build-that-will-not-say-where-it-lives-is-a-stray-too
}

// MARK: - Helpers

private extension AStrayBuildSomewhereElseDoesNotRetireItTests {
  /// A daemon serving on a real socket, with a real binary at a real path.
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

    /// A different cowork, built somewhere that is not the install.
    func buildSomewhereElse(named name: String) throws -> String {
      let path = root.url.appending(path: name).path(percentEncoded: false)
      try Data("a debug build from \(name)".utf8).write(to: URL(filePath: path))
      return path
    }

    func stating(at path: String? = nil) -> SessionHello {
      Introduction(
        of: MockStatedProcess(
          environment: ["COWORK_SESSION": "s_stray"], executablePath: path ?? binary,
        ),
      ).hello(recordsPath: DaemonStage.recordsPath, configurationPath: root.configuration)
    }
  }
}
