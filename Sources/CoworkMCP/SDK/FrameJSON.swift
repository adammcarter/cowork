import CoworkToolKit
import Foundation

enum FrameJSON {
  /// Bound nesting before recursive Codable decoding, ignoring brackets inside strings.
  static func read(_ line: String) -> JSON? {
    var depth = 0
    var quoted = false
    var escaped = false
    for byte in line.utf8 {
      if escaped {
        escaped = false
        continue
      }
      if quoted, byte == 92 {
        escaped = true
        continue
      }
      if byte == 34 {
        quoted.toggle()
        continue
      }
      if quoted {
        continue
      }
      if byte == 91 || byte == 123 {
        depth += 1
      }
      if byte == 93 || byte == 125 {
        depth -= 1
      }
      if depth > 64 {
        return nil
      }
    }
    return try? JSONDecoder().decode(JSON.self, from: Data(line.utf8))
  }
}
