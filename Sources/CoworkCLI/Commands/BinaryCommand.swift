import ArgumentParser
import CoworkTools

/// The `cowork` executable. `stdio` is the only verb a host launches; with no
/// verb it prints its help and exits 0, and an unknown verb is a usage error.
public struct BinaryCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "cowork",
    abstract: "Dispatch work to other agents and watch it.",
    version: CoworkVersion.current,
    subcommands: [
      StdioCommand.self,
      ServeCommand.self,
      WorkerCommand.self,
      HistoryCommand.self,
      DaemonCommand.self,
      StopCommand.self,
      StatusCommand.self,
    ],
  )
  public init() {}

  /// A bare `cowork` never starts a session: it asks for its own help, which
  /// ArgumentParser prints to stdout before exiting 0.
  public func run() async throws {
    throw CleanExit.helpRequest(self)
  }
}

public extension BinaryCommand {
  /// Parses an invocation as ArgumentParser does, once its first word is known
  /// to be a verb or an option. A first word that names no verb is refused as
  /// that unknown command, with the verbs there are, so a stale
  /// `cowork connect --config …` is told its verb is gone rather than that
  /// `--config` is an unknown option. A usage error, exit 64, like any other.
  static func parseInvocation(_ arguments: [String]) throws -> any ParsableCommand {
    let verbs = configuration.subcommands.map(verb(of:))
    if let word = arguments.first, !word.hasPrefix("-"), word != "help", !verbs.contains(word) {
      throw ValidationError(
        "unknown command '\(word)'. The commands are \(verbs.joined(separator: ", ")).",
      )
    }
    return try parseAsRoot(arguments)
  }
}

private extension BinaryCommand {
  /// A named function, not a key path: `\._commandName` over an existential
  /// metatype crashes Swift 6.4.2's SIL generation.
  static func verb(of command: any ParsableCommand.Type) -> String {
    command._commandName
  }
}
