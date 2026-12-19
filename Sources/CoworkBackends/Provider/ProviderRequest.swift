import CoworkConfig
import CoworkContract
import Foundation

enum ProviderRequest {
  static func build(
    _ provider: any ProviderDescribing,
    model: String,
    task: String,
    standing: String?,
    secret: String?,
  ) throws -> URLRequest {
    guard !model.isEmpty, !task.isEmpty, task.utf8.count <= 65536,
          (standing?.utf8.count ?? 0) <= 65536 else { throw BackendFailure.malformedBody }
    let path = provider.chatPath ?? standardPath(for: provider.kind)
    let base = provider.baseURL.hasSuffix("/") ? String(provider.baseURL.dropLast()) : provider
      .baseURL
    let leaf = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard let url = URL(string: base + "/" + leaf), ["https", "http"].contains(url.scheme),
          url.host != nil, url.user == nil, url.password == nil,
          url.fragment == nil else { throw BackendFailure.invalidEndpoint }
    var request = URLRequest(
      url: url,
      cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: TimeInterval.greatestFiniteMagnitude,
    )
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    var messages: [[String: String]] = []
    var payload: [String: Any] = ["model": model, "stream": false]
    switch provider.kind {
    case .anthropic:
      payload["max_tokens"] = 4096
      payload["system"] = standing
      request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
      if let secret {
        request.setValue(secret, forHTTPHeaderField: "x-api-key")
      }
    case .openAICompatible:
      if let standing {
        messages.append(["role": "system", "content": standing])
      }
      if let secret {
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
      }
    }
    messages.append(["role": "user", "content": task])
    payload["messages"] = messages
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
    return request
  }

  /// The path a dialect answers on when the row names none.
  ///
  /// Switched rather than tested, and with no `default`: a wire format added
  /// later is a compile error here instead of being posted to whichever
  /// dialect's endpoint happened to be on the far side of a ternary.
  private static func standardPath(for kind: ProviderKind) -> String {
    switch kind {
    case .anthropic: "/v1/messages"
    case .openAICompatible: "/v1/chat/completions"
    }
  }
}
