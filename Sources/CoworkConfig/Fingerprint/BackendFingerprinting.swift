import CoworkContract
import CoworkFiles

/// Measures the same immutable configuration snapshot the launcher consumes.
public protocol BackendFingerprinting: Sendable {
  /// Every stable input that decides what the process is, field by field.
  func snapshot(
    _ row: String,
    in configuration: any ConfigurationDescribing,
  ) throws -> BackendSnapshot
  /// The one string an acknowledgement names that issuer by.
  func fingerprint(_ row: String, in configuration: any ConfigurationDescribing) throws -> String
}

public extension BackendFingerprinting {
  func fingerprint(_ row: String, in configuration: any ConfigurationDescribing) throws -> String {
    try snapshot(row, in: configuration).digest
  }

  /// A fingerprinter that states a digest rather than measuring one describes
  /// no fields, and a refusal built from it carries no diff instead of an
  /// invented one.
  func snapshot(
    _: String,
    in _: any ConfigurationDescribing,
  ) throws -> BackendSnapshot {
    BackendSnapshot(fields: [])
  }
}

public func backendFingerprinter(
  resolving credentials: any Credentials = EnvironmentCredentials([:]),
  committing commitment: any ValueCommitting = KeyedCommitment.processWide,
) -> any BackendFingerprinting {
  ConfigurationFingerprint(credentials: credentials, commitment: commitment)
}
