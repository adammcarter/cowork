package enum DiagnosticLevel: String, CaseIterable, Sendable {
  case debug
  case info
  case notice
  case warning
  case error
  case critical
  case alert
  case emergency

  func permits(_ level: DiagnosticLevel) -> Bool {
    let levels = Self.allCases
    return (levels.firstIndex(of: level) ?? 0) >= (levels.firstIndex(of: self) ?? 0)
  }
}
