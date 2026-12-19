import CoworkContract
import Foundation

package actor ReadCursors {
  package init() {}
  private var entries: [String: ReadCursor] = [:]
  private var order: [String] = []

  package func retain(_ cursor: ReadCursor) -> String {
    let key = "cw1_" + UUID().uuidString
    if order.count == 128 {
      entries[order.removeFirst()] = nil
    }
    entries[key] = cursor
    order.append(key)
    return key
  }

  package func read(_ key: String, tool: String, fingerprint: JSON) throws -> ReadCursor {
    guard key.utf8.count <= 256, let cursor = entries[key], cursor.tool == tool,
          Self.exact(cursor.fingerprint, fingerprint)
    else {
      throw ToolFailure(
        owner: CursorRefusal.invalid("expired, foreign, malformed or changed query"),
        "expired, foreign, malformed or changed query",
      )
    }
    return cursor
  }

  private static func exact(_ lhs: JSON, _ rhs: JSON) -> Bool {
    // Swift String equality normalizes Unicode; the wire's exact filters do not.
    (try? lhs.bytes()) == (try? rhs.bytes())
  }
}
