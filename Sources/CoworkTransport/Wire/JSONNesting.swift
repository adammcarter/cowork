import Foundation

/// Whether bytes are UTF-8 and shallow enough to hand to a recursive JSON parser.
package enum JSONNesting {
  /// The most levels of arrays and objects a parser is handed.
  package static let bound = 64

  /// Counts brackets before any parse, ignoring those inside strings.
  ///
  /// Foundation also reads UTF-16 and UTF-32, whose bytes this count cannot
  /// follow. Their JSON always holds a NUL byte and UTF-8 JSON never does.
  package static func isWithinBound(_ bytes: Data) -> Bool {
    var depth = 0
    var quoted = false
    var escaped = false
    for byte in bytes {
      if byte == 0 {
        return false
      }
      if escaped {
        escaped = false
        continue
      }
      if quoted, byte == UInt8(ascii: "\\") {
        escaped = true
        continue
      }
      if byte == UInt8(ascii: "\"") {
        quoted.toggle()
        continue
      }
      if quoted {
        continue
      }
      if byte == UInt8(ascii: "[") || byte == UInt8(ascii: "{") {
        depth += 1
      }
      if byte == UInt8(ascii: "]") || byte == UInt8(ascii: "}") {
        depth -= 1
      }
      if depth > bound {
        return false
      }
    }
    return true
  }
}
