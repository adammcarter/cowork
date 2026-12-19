import CoworkContract
import CoworkFailures
import CoworkTransport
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
    if written.count > LineFrames.ceiling, let answer = value as? SessionAnswer {
      return try encode(SessionAnswer(
        request: ClientExcerpt.of(answer.request),
        result: .failed(DaemonRefusal.answerTooLarge.said),
      ))
    }
    return Array(written)
  }

  /// What a line says, or a refusal BY NAME.
  public func decode<T: Decodable>(
    _ type: T.Type, from line: String,
  ) throws(FramingRefusal) -> T {
    let data: Data
    if type == SessionAsk.self {
      guard let prepared = try? RegistryShape.prepare(Data(line.utf8)) else {
        throw .notSomethingCoworkSays(ClientExcerpt.of(line))
      }
      data = prepared
    } else {
      data = Data(line.utf8)
    }
    guard let said = try? JSONDecoder().decode(type, from: data) else {
      throw .notSomethingCoworkSays(ClientExcerpt.of(line))
    }
    if let ask = said as? SessionAsk, !RegistryInput.valid(ask) {
      throw .notSomethingCoworkSays(ClientExcerpt.of(line))
    }
    return said
  }
}
