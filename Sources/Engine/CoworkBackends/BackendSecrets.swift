import CoworkConfig
import CoworkWorkers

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

  func environment(
    _ row: any CLIDescribing,
    configuration: any ConfigurationDescribing,
    model: String?,
    workspace: String?,
  ) throws -> WorkerEnvironment {
    let fronting: String?
    if row.providers.isEmpty {
      fronting = nil
    } else {
      guard let model,
            let separator = model.firstIndex(of: "/") else { throw BackendFailure.proofUnavailable }
      fronting = String(model[..<separator])
    }
    do {
      return try EnvironmentBuilder(credentials: credentials).build(
        for: row,
        providers: configuration
          .providers,
        fronting: fronting,
        values: TokenValues([
          .workspace: workspace ?? "",
          .model: model ?? "",
        ]),
      )
    } catch {
      switch error {
      case .credentialUnavailable: throw BackendFailure.credentialUnavailable
      case .credentialSource: throw BackendFailure.credentialSource
      default: throw BackendFailure.proofUnavailable
      }
    }
  }
}
