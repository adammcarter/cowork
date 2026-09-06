import Foundation

/// JSON ON ONE LINE, both ways.
///
/// The one place a message becomes bytes and bytes become a message, so the
/// framing and the encoding cannot drift apart: whatever this writes, the
/// framer reads back as exactly one message.
public struct WireCoder: Sendable {
  public init() {}

  /// One message's bytes, with no newline: the framing belongs to the wire, and
  /// JSON escapes every control character, so a message can never carry the
  /// byte that says where it ends.
  public func encode(_ value: some Encodable) throws(FramingRefusal) -> [UInt8] {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let written = try? encoder.encode(value) else {
      throw .notSomethingCoworkSays("cowork could not write this message")
    }
    return Array(written)
  }

  /// What a line says, or a refusal BY NAME.
  public func decode<T: Decodable>(
    _ type: T.Type, from line: String,
  ) throws(FramingRefusal) -> T {
    guard let said = try? JSONDecoder().decode(type, from: Data(line.utf8)) else {
      throw .notSomethingCoworkSays(line)
    }
    return said
  }
}
