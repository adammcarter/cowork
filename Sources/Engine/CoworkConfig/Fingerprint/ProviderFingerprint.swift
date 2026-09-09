import CryptoKit
import Foundation

public func providerFingerprinter() -> any BackendFingerprinting {
  ProviderFingerprint()
}

/// Endpoint facts are independent of a CLI that happens to have the same name.
struct ProviderFingerprint: BackendFingerprinting {
  func fingerprint(_ name: String, in configuration: any ConfigurationDescribing) throws -> String {
    guard let provider = configuration.providers[name]
    else { throw CocoaError(.coderValueNotFound) }
    let values = [
      "name": name,
      "kind": provider.kind.rawValue,
      "baseURL": provider.baseURL,
      "chatPath": provider.chatPath ?? "",
      "modelsPath": provider.modelsPath ?? "",
      "credential": provider.credential?.variable ?? "",
      "attachment": configuration.general.attachment.rawValue,
    ]
    let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
