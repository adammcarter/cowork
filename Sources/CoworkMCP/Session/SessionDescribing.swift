import CoworkToolKit

package protocol SessionDescribing: Sendable {
  var serverInfo: JSON { get }
  var logger: String { get }
  var introductionFailure: String { get }
}
