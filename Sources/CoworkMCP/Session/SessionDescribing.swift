import CoworkFailures
import CoworkToolKit

package protocol SessionDescribing: Sendable {
  var serverInfo: JSON { get }
  /// What every call is answered while the daemon will not take the session.
  var introductionFailure: SaidFailure { get }
}
