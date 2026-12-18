// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#line
/// A failure as one line for a process's own stderr or a person's terminal:
/// `cowork: <error|notice> <word> id=<id> detail=<detail>`.
///
/// The detail passes the one escape grammar and is cut to `detailBytes`, so
/// text found on disk can neither break the line nor run on. The word and the
/// id cannot hold text, so they are written as they are.
public enum FailureLine {
  /// The most the detail may take on the line, escaped, the cut mark included.
  public static let detailBytes = 1024

  private static let cutMark = "…"

  public static func of(_ failure: any FailureNaming) -> String {
    var words = ["cowork:", failure.word.kind == .fault ? "error" : "notice", failure.word.text]
    if let id = failure.subject {
      words.append("id=" + id)
    }
    if let detail = failure.detail {
      words.append("detail=" + bounded(detail))
    }
    return words.joined(separator: " ")
  }

  /// The text escaped whole when it fits; otherwise as many whole tokens as
  /// fit beside the cut mark.
  public static func bounded(_ text: String) -> String {
    let width = text.unicodeScalars.reduce(0) { $0 + HostileScalars.width(of: $1) }
    guard width > detailBytes else { return HostileScalars.escaping(text) }

    let budget = detailBytes - cutMark.utf8.count
    var used = 0
    var kept = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      let cost = HostileScalars.width(of: scalar)
      guard used + cost <= budget else { break }
      used += cost
      kept.append(scalar)
    }
    return HostileScalars.escaping(String(kept)) + cutMark
  }
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#line
