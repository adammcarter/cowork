import CoworkToolKit

package protocol DiagnosticSampling: Sendable {
  func sample() async -> [any DiagnosticReporting]
  /// What the session noticed while answering, not yet said: drained, so each
  /// is said once. A requirement, so a host's own is the one called.
  func noticed() async -> [any DiagnosticReporting]
}

package extension DiagnosticSampling {
  /// Nothing noticed outside a sample.
  func noticed() async -> [any DiagnosticReporting] {
    []
  }
}
