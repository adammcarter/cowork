import CoworkToolKit
import CoworkTransport
import Foundation

enum FrameJSON {
  /// Bound nesting before recursive Codable decoding.
  static func read(_ line: String) -> JSON? {
    let bytes = Data(line.utf8)
    guard JSONNesting.isWithinBound(bytes) else { return nil }
    return try? JSONDecoder().decode(JSON.self, from: bytes)
  }
}
