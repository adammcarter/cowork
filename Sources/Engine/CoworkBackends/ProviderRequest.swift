import CoworkConfig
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
    let path = provider
      .chatPath ?? (provider.kind == .anthropic ? "/v1/messages" : "/v1/chat/completions")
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
    if provider.kind == .anthropic {
      payload["max_tokens"] = 4096
      payload["system"] = standing
      request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
      if let secret {
        request.setValue(secret, forHTTPHeaderField: "x-api-key")
      }
    } else {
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
}
