import CoworkContract
import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkToolKit
import CoworkTransport

// @use-case:binary.surface2.legacy-history#command-line-failure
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

  /// `failure` as the fields of one JSON line: its word, the id it is about
  /// when there is one, and its detail escaped and bounded as on the line.
  public static func fields(of failure: any FailureNaming) -> JSON {
    var fields: [String: JSON] = ["refusal": .string(failure.word.text)]
    if let id = failure.subject {
      fields["id"] = .string(id)
    }
    if let detail = failure.detail {
      fields["detail"] = .string(FailureLine.bounded(detail))
    }
    return .object(fields)
  }
}

// @use-case:end binary.surface2.legacy-history#command-line-failure
