import CoworkToolKit

package protocol DiagnosticSampling: Sendable {
  func sample() async -> [any DiagnosticReporting]
}
