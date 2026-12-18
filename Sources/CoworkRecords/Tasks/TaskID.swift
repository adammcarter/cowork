/// The name a host gave one of its tasks: base64url, as a host mints it, and
/// never a dispatch id, so the two can never be read for each other.
///
/// A closed grammar, because the id becomes a directory name.
public struct TaskID: Hashable, Sendable, Codable, CustomStringConvertible {
  public static let lengths = 16 ... 128
  public static let alphabet: Set<Character> = Set(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_",
  )

  public let value: String

  /// Parses a spelling; nil unless it is exactly a task id.
  public init?(_ value: String) {
    guard Self.lengths.contains(value.count), value.allSatisfy(Self.alphabet.contains),
          DispatchID(value) == nil else { return nil }
    self.value = value
  }

  public var description: String {
    value
  }

  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    guard let id = TaskID(text) else {
      throw DecodingError.dataCorrupted(.init(
        codingPath: decoder.codingPath, debugDescription: "not a task id",
      ))
    }
    self = id
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(value)
  }
}
