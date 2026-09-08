/// A standing file is a literal relative path beneath the dispatch workspace.
/// Only the leading workspace token may be substituted.
public struct StandingFileTemplate: Equatable, Sendable {
  public let relativePath: String

  public init?(_ template: String) {
    let prefix = "{workspace}/"
    guard template.hasPrefix(prefix) else { return nil }
    let relative = String(template.dropFirst(prefix.count))
    let segments = relative.split(separator: "/", omittingEmptySubsequences: false)
    guard !segments.isEmpty,
          segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
          !relative.contains("\0"), !relative.contains("{"), !relative.contains("}")
    else { return nil }
    relativePath = relative
  }
}
