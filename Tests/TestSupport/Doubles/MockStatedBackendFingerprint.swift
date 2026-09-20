import CoworkConfig

public struct MockStatedBackendFingerprint: BackendFingerprinting {
  public let value: String
  public init(_ value: String) {
    self.value = value
  }

  public func fingerprint(_ row: String, in configuration: any ConfigurationDescribing) -> String {
    value
  }
}
