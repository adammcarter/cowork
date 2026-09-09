import Foundation

/// Redact both bytes before decoding and decoded strings (JSON escaping is not a secret boundary).
struct BackendRedaction: Sendable {
  let secrets: [String]
  func text(_ text: String) -> String {
    secrets.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.reduce(text) {
      $0.replacingOccurrences(of: $1, with: "[REDACTED]")
    }
  }

  func bytes(_ bytes: Data) -> Data {
    var result = bytes
    for secret in secrets.filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) {
      let needle = Data(secret.utf8)
      var offset = 0
      while offset < result.count, let range = result.range(
        of: needle,
        in: offset ..< result.count,
      ) {
        let replacement = Data("[REDACTED]".utf8)
        result.replaceSubrange(range, with: replacement)
        offset = range.lowerBound + replacement.count
      }
    }
    return result
  }
}
