import ArgumentParser
import CoworkContract
import CoworkDaemon
import CoworkFailures
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.commands.declared-command-inventory", .timeLimit(.minutes(1)))
struct DeclaredCommandInventoryTests {
  // @use-case:binary.commands.declared-command-inventory#unit-tests.declared
  @Test func declared() throws {
    #expect(BinaryCommand.configuration.subcommands.count == 6)
    #expect(BinaryCommand.configuration.defaultSubcommand == nil)
    #expect(try BinaryCommand.parseAsRoot(["stdio"]) is StdioCommand)
    #expect(try BinaryCommand.parseAsRoot(["worker"]) is WorkerCommand)
    #expect(throws: (any Error).self) { try BinaryCommand.parseAsRoot(["stdioo"]) }
    #expect(throws: (any Error).self) { try BinaryCommand.parseAsRoot(["monitor", "d_1"]) }
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.declared

  // @use-case:binary.commands.declared-command-inventory#unit-tests.a-bare-cowork-prints-help
  @Test
  func `a bare cowork prints help and exits 0, starting no session`() async throws {
    let parsed = try BinaryCommand.parseAsRoot([])
    #expect(parsed is BinaryCommand)
    var root = try #require(parsed as? any AsyncParsableCommand)

    let error = await #expect(throws: (any Error).self) {
      try await root.run()
    }

    let ending = try #require(error)
    let help = BinaryCommand.fullMessage(for: ending)
    #expect(BinaryCommand.exitCode(for: ending) == .success)
    #expect(help.contains("stdio"))
    #expect(!help.contains("connect"))
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.a-bare-cowork-prints-help

  // @use-case:binary.commands.declared-command-inventory#unit-tests.an-unknown-verb-fails-with-64
  @Test(arguments: [
    ["connect"],
    ["nonsense"],
    ["stdioo"],
    ["monitor", "d_1"],
    ["nonsense", "x"],
    ["connect", "--config", "/x", "--records", "/y"],
  ])
  func `an unknown verb fails with 64, naming the verb and the verbs there are`(
    arguments: [String],
  ) throws {
    let error = #expect(throws: (any Error).self) {
      try BinaryCommand.parseInvocation(arguments)
    }

    let refusal = try #require(error)
    let message = BinaryCommand.message(for: refusal)
    #expect(BinaryCommand.exitCode(for: refusal) == .validationFailure)
    #expect(message.contains("unknown command '\(arguments[0])'"), "\(message)")
    #expect(message.contains("stdio, serve, worker, daemon, stop, status"), "\(message)")
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.an-unknown-verb-fails-with-64

  // @use-case:binary.commands.declared-command-inventory#unit-tests.known-invocations-parse-as-before
  @Test
  func `a known verb, help and the version parse as ArgumentParser's own`() throws {
    #expect(try BinaryCommand.parseInvocation([]) is BinaryCommand)
    #expect(try BinaryCommand.parseInvocation(["stdio", "--config", "/x"]) is StdioCommand)
    #expect(try BinaryCommand.parseInvocation(["worker"]) is WorkerCommand)
    #expect(try !(BinaryCommand.parseInvocation(["help", "stdio"]) is BinaryCommand))

    let version = #expect(throws: (any Error).self) {
      try BinaryCommand.parseInvocation(["--version"])
    }
    #expect(try BinaryCommand.exitCode(for: #require(version)) == .success)

    let option = #expect(throws: (any Error).self) {
      try BinaryCommand.parseInvocation(["--bogus"])
    }
    #expect(try BinaryCommand.exitCode(for: #require(option)) == .validationFailure)
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.known-invocations-parse-as-before

  // @use-case:binary.commands.declared-command-inventory#unit-tests.a-verb-without-a-host-reaches-nothing
  @Test(arguments: ["stdio", "worker", "serve", "daemon", "status", "stop"])
  func `a verb run without a host asks for its help and reaches nothing`(
    verb: String,
  ) async throws {
    let root = try TemporaryRoot()
    let parsed = try BinaryCommand.parseAsRoot(Self.isolated(verb, in: root))
    #expect(parsed is any HostedCommand)
    var command = try #require(parsed as? any AsyncParsableCommand)

    let error = await #expect(throws: (any Error).self) {
      try await command.run()
    }

    let ending = try #require(error)
    #expect(BinaryCommand.exitCode(for: ending) == .success)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.url.path).isEmpty)
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.a-verb-without-a-host-reaches-nothing

  // @use-case:binary.commands.declared-command-inventory#unit-tests.an-unnamed-path-resolves-in-the-hosts-home
  @Test func `an unnamed path resolves in the home of the host the verb is handed`() throws {
    let host = try MockBinaryHost(environment: ["COWORK_SESSION": "s_host"])
    let options = try BinaryOptions.parse([])

    let hello = try options.hello(on: host)

    #expect(hello.configurationPath == host.home + "/.cowork/config.toml")
    #expect(hello.recordsPath == host.home + "/.cowork/records")
    #expect(hello.environment == ["COWORK_SESSION": "s_host"])
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.an-unnamed-path-resolves-in-the-hosts-home

  // @use-case:binary.commands.declared-command-inventory#unit-tests.a-failure-ends-a-command-in-one-line
  @Test(arguments: [
    (RecordStoreFailure.unreadable(nil, Self.hostileDetail), 74),
    (SocketRefusal.pathTooLongForASocket(Self.hostileDetail, ceiling: 104), 74),
    (ConfigurationFault(path: Self.hostileDetail, reason: "will not load"), 78),
    (CocoaError(.fileReadCorruptFile), 70),
  ] as [(any Error, Int32)])
  func `a failure that ends a command is one escaped line with its word and kept status`(
    _ error: any Error,
    status: Int32,
  ) {
    let word = UnwordedFailure.naming(error).word.text

    let said = CommandLineFailure(error)

    #expect(said.line.hasPrefix("cowork: error \(word) detail="), "\(said.line)")
    #expect(!Self.isRaw(said.line))
    #expect(said.status == status)
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.a-failure-ends-a-command-in-one-line

  // @use-case:binary.commands.declared-command-inventory#unit-tests.a-failure-keeps-its-own-status
  @Test func `a failure that carries its own status keeps it, as no daemon available keeps 69`() {
    let failure = BinaryFailure(DaemonStartFailure.unavailable, status: 69)

    #expect(failure.status == 69)
    #expect(failure.message.hasPrefix("cowork: error "), "\(failure.message)")
    #expect(!Self.isRaw(failure.message))
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.a-failure-keeps-its-own-status

  // @use-case:binary.commands.declared-command-inventory#unit-tests.control-verbs-reach-only-the-hosts-daemon
  @Test func `status and stop reach only the daemon of the host they are handed`() async throws {
    let host = try MockBinaryHost(controlling: MockDaemonControl(pid: 4321))
    let status = try #require(BinaryCommand.parseAsRoot(["status"]) as? any HostedCommand)
    let stop = try #require(BinaryCommand.parseAsRoot(["stop"]) as? any HostedCommand)

    try await status.run(on: host)
    #expect(await host.controlling.signalled.isEmpty)
    try await stop.run(on: host)

    #expect(await host.controlling.signalled == [4321])
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.control-verbs-reach-only-the-hosts-daemon

  // @use-case:binary.commands.declared-command-inventory#unit-tests.a-detached-start-connects-through-the-host
  @Test func `a detached daemon start connects through the host's own way in`() async throws {
    let host = try MockBinaryHost(connecting: MockBinaryConnection(absences: 1))
    let detach = try #require(
      BinaryCommand.parseAsRoot(["daemon", "--detach"]) as? any HostedCommand,
    )

    let starting = Task { try await detach.run(on: host) }
    await host.dial.advance(by: .milliseconds(250), onceParked: 1)
    try await starting.value

    #expect(await host.connecting.starts == 1)
    #expect(await host.connecting.daemon.hellos.map(\.recordsPath) == [
      host.home + "/.cowork/records",
    ])
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.a-detached-start-connects-through-the-host
}

private extension DeclaredCommandInventoryTests {
  /// A verb with its config and records named inside `root`, so a verb that
  /// did reach for them would reach a temporary directory, never `~/.cowork`.
  static func isolated(_ verb: String, in root: TemporaryRoot) -> [String] {
    [
      verb,
      "--config",
      root.url.appending(path: "config.toml").path,
      "--records",
      root.url.appending(path: "records").path,
    ]
  }

  /// A path, an escape sequence, a bidi override and a line break.
  static let hostileDetail = "/tmp/someone/records\u{1B}[31m\u{202E}\nend"

  /// Whether `line` carries a raw escape, bidi override or line break.
  static func isRaw(_ line: String) -> Bool {
    line.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E || $0 == "\n" }
  }
}
