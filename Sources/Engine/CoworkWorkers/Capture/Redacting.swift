import Foundation

/// One stream's redaction state. Only returned bytes may reach public storage.
public protocol Redacting: Sendable {
  mutating func consume(_ bytes: Data) -> Data
  mutating func finish() -> Data
}

/// Match only credentials resolved for this launch, using legacy's twelve-byte floor.
public func credentialRedactor(secrets: Set<String>) -> any Redacting {
  CredentialRedactor(secrets: secrets)
}
