import CoworkToolKit

package protocol DiagnosticReporting: Sendable {
  var level: DiagnosticLevel { get }
  var data: JSON { get }
}
