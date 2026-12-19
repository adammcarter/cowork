import CoworkContract
import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkTransport

// @use-case:binary.commands.declared-command-inventory#command-line-failure
/// A failure as a person reads it on the terminal: its word, the id it is
/// about, and its detail through the one escape grammar, so text found on
/// disk can neither break the line nor drive the terminal.
public struct CommandLineFailure: Equatable, Sendable {
  /// The one line written to stderr.
  public let line: String
  /// What the process exits with: 74 for a storage or socket failure, 78 for
  /// a configuration fault, 70 for anything else.
  public let status: Int32

  /// `error` said by its word, or as failure.unworded with its description
  /// as the detail.
  public init(_ error: any Error) {
    line = FailureLine.of(UnwordedFailure.naming(error))
    status = switch error {
    case is SocketRefusal, is OutputStoreFailure, is RecordStoreFailure: 74
    case is ConfigurationFault: 78
    default: 70
    }
  }
}

// @use-case:end binary.commands.declared-command-inventory#command-line-failure
