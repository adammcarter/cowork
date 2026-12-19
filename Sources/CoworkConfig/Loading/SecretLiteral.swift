/// A deliberately narrow heuristic, not a detector for every possible secret.
/// Empty strings and whole token placeholders are not literal credentials.
/// Ordinary values such as QUIET=1 remain valid.
enum SecretLiteral {
  static func matches(name: String, value: String) -> Bool {
    guard !value.isEmpty, value.wholeMatch(of: /(?:\{[a-z_]+\})+/) == nil else { return false }
    let upper = name.uppercased()
    return ["_KEY", "_TOKEN", "_SECRET", "PASSWORD"].contains { upper.hasSuffix($0) }
      || ["sk-", "ghp_", "github_pat_", "xoxb-", "xoxp-"].contains { value.hasPrefix($0) }
  }
}
