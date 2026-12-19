import CoworkToolKit

// @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#task-ending
/// How the work a task watched came to its end, as the session hands it to
/// the task's status.
///
/// A worker that failed is a tool reporting an error, which completes its
/// task with `isError`: SDK 1.0.0 keeps status `failed` for a protocol error
/// at 2026-07-28. A worker that was cancelled ends its task cancelled, and
/// since a cancelled task carries no result, its answer travels as the task's
/// status message.
package enum TaskEnding: Sendable, Equatable {
  /// The task completes with this rendered answer as its result.
  case completed(JSON)
  /// The worker was cancelled: the task ends cancelled, told this rendered
  /// answer as its status message.
  case cancelled(JSON)
}

extension TaskEnding {
  /// A rendered answer as one status message: its text, then a
  /// `<title>: <uri>` line for each resource it links, so a reader that is
  /// shown only the message still learns where the transcript is.
  static func statusMessage(_ answer: JSON) -> String {
    let blocks = answer["content"].array ?? []
    let texts = blocks.compactMap { $0["type"] == "text" ? $0["text"].string : nil }
    let links = blocks.compactMap { block -> String? in
      guard block["type"] == "resource_link", let uri = block["uri"].string else { return nil }
      return (block["title"].string ?? block["name"].string ?? "Link") + ": " + uri
    }
    return (texts + links).joined(separator: "\n")
  }
}

// @use-case:end tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#task-ending
