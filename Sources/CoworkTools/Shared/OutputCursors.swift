import Foundation

actor OutputCursors {
  private var entries: [String: OutputCursor] = [:]
  private var order: [String] = []
  func read(_ key: String) throws -> OutputCursor {
    guard let value = entries[key] else { throw ToolFailure(message: "cursorInvalid") }
    return value
  }

  func save(_ cursor: OutputCursor) -> String {
    let key = UUID().uuidString
    entries[key] = cursor
    order.append(key)
    if order.count > 128 {
      entries.removeValue(forKey: order.removeFirst())
    }
    return key
  }
}
