import CoworkContract
import CoworkFiles
import Foundation

public func providerFingerprinter() -> any BackendFingerprinting {
  ProviderFingerprint()
}

/// Endpoint facts are independent of a CLI that happens to have the same name.
struct ProviderFingerprint: BackendFingerprinting {
  func snapshot(
    _ name: String,
    in configuration: any ConfigurationDescribing,
  ) throws -> BackendSnapshot {
    guard let provider = configuration.providers[name]
    else { throw CocoaError(.coderValueNotFound) }
    return BackendSnapshot(fields: [
      BackendField(name: "name", value: name),
      BackendField(name: "kind", value: provider.kind.rawValue),
      BackendField(name: "base_url", value: provider.baseURL),
      BackendField(name: "chat_path", value: provider.chatPath ?? "absent"),
      BackendField(name: "models_path", value: provider.modelsPath ?? "absent"),
      BackendField(name: "credential", value: provider.credential?.variable ?? "absent"),
      BackendField(name: "attachment", value: configuration.general.attachment.rawValue),
    ])
  }
}
