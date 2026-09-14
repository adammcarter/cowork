/// Readable dispatch diagnostics, including the independently captured teardown hook.
public enum OutputSource: String, Codable, Equatable, Sendable {
  case stdout
  case stderr
  /// What the worker said on its way to the answer, for a row whose stdout an
  /// extractor reads. Empty for a raw row, whose stdout already is its stream.
  case transcript
  case teardown
}
