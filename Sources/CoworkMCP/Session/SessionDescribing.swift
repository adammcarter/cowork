import CoworkFailures
import CoworkToolKit

package protocol SessionDescribing: Sendable {
  var serverInfo: JSON { get }
  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#describing
  /// How to use this session, for the client's model: a constant text, the
  /// same on every discover.
  var instructions: String { get }
  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#describing
  /// What every call is answered while the daemon will not take the session.
  var introductionFailure: SaidFailure { get }
}
