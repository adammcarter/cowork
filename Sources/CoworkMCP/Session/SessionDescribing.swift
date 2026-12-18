import CoworkToolKit

package protocol SessionDescribing: Sendable {
  var serverInfo: JSON { get }
  var introductionFailure: String { get }
}
