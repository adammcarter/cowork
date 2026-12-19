import CoworkConfig
import CoworkContract

struct BackendSecrets: Sendable {
  let credentials: any Credentials
  func resolve(_ reference: CredentialReference?) throws -> String? {
    guard let reference else { return nil }
    let value: String?
    do { value = try credentials.value(for: reference) } catch {
      throw BackendFailure.credentialSource
    }
    guard let value, !value.isEmpty else { throw BackendFailure.credentialUnavailable }
    return value
  }
}
