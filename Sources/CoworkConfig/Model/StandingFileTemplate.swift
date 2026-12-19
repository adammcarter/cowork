/// A standing file names the CARRIER, not a location.
///
/// The shipped spelling anchors it with `{workspace}` and that anchor is
/// syntax: the carrier is written under cowork's own records root, never into
/// the user's tree. What the template supplies is the relative name beneath the
/// dispatch's own standing directory, and every spelling that could reach out
/// of that directory is refused where the line was written.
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
