/// Measures the same immutable configuration snapshot the launcher consumes.
public protocol BackendFingerprinting: Sendable {
  func fingerprint(_ row: String, in configuration: any ConfigurationDescribing) throws -> String
}

public func backendFingerprinter() -> any BackendFingerprinting {
  ConfigurationFingerprint()
}
