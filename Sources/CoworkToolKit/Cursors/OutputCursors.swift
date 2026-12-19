import CoworkRegistry
import Foundation

package actor OutputCursors {
  package init() {}
  private var entries: [String: OutputCursor] = [:]
  private var order: [String] = []
  package func read(_ key: String) throws -> OutputCursor {
    guard let value = entries[key]
    else { throw ToolFailure(owner: CursorRefusal.invalid("never issued")) }
    return value
  }

  package func save(_ cursor: OutputCursor) -> String {
    let key = UUID().uuidString
    entries[key] = cursor
    order.append(key)
    if order.count > 128 {
      entries.removeValue(forKey: order.removeFirst())
    }
    return key
  }
}
