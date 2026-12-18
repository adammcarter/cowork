import ArgumentParser
import CoworkDaemon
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
    #expect(BinaryCommand.configuration.subcommands.count == 7)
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
    #expect(message.contains("stdio, serve, worker, history, daemon, stop, status"), "\(message)")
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

  // @use-case:binary.commands.declared-command-inventory#unit-tests.only-the-executable-reaches-a-daemon
  @Test(arguments: ["stdio", "worker", "serve", "daemon", "status", "stop"])
  func `a verb run outside the executable is refused before it reaches a daemon`(
    verb: String,
  ) async throws {
    let root = try TemporaryRoot()
    let parsed = try BinaryCommand.parseAsRoot(Self.isolated(verb, in: root))
    var command = try #require(parsed as? any AsyncParsableCommand)

    let error = await #expect(throws: BinaryFailure.self) {
      try await command.run()
    }

    #expect(error?.status == 70)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.url.path).isEmpty)
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.only-the-executable-reaches-a-daemon

  // @use-case:binary.commands.declared-command-inventory#unit-tests.no-path-resolves-to-the-home-outside-the-executable
  @Test func `no path resolves to the home outside the executable`() throws {
    let root = try TemporaryRoot()
    let options = try BinaryOptions.parse(Array(Self.isolated("", in: root).dropFirst()))

    // The hello is discarded, never shown: a failure would print the
    // environment it carries, credentials and all.
    #expect(throws: BinaryFailure.self) {
      _ = try options.hello()
    }
    #expect(BinaryPaths.defaultRecords().isEmpty)
    #expect(throws: (any Error).self) {
      try HistoryCommand.parse([])
    }
  }

  // @use-case:end binary.commands.declared-command-inventory#unit-tests.no-path-resolves-to-the-home-outside-the-executable
}

private extension DeclaredCommandInventoryTests {
  /// A verb with its config and records named inside `root`, so even a gate
  /// that failed would reach a temporary directory, never `~/.cowork`.
  static func isolated(_ verb: String, in root: TemporaryRoot) -> [String] {
    [
      verb,
      "--config",
      root.url.appending(path: "config.toml").path,
      "--records",
      root.url.appending(path: "records").path,
    ]
  }
}
