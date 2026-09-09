/// Readable dispatch diagnostics, including the independently captured teardown hook.
public enum OutputSource: String, Codable, Equatable, Sendable {
  case stdout
  case stderr
  case teardown
}
