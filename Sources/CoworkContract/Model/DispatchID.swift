import Foundation

/// The name of one dispatch: `d_` and twenty-six characters from a fixed
/// alphabet, minted by cowork and never by a caller.
///
/// A closed grammar, because the id becomes a directory name and a monitor
/// token and appears in shell commands cowork mints: native spellings use `[0-9A-Z]`; historical UUIDs may also be read, and a string that does not match is not an id.
public struct DispatchID: Hashable, Sendable, Codable, CustomStringConvertible {
  public static let prefix = "d_"
  public static let bodyLength = 26
  public static let alphabet: Set<Character> = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

  public let value: String

  /// Parses a spelling; nil unless it is exactly an id.
  public init?(_ value: String) {
    guard value.hasPrefix(Self.prefix) else { return nil }
    let body = value.dropFirst(Self.prefix.count)
    guard (body.count == Self.bodyLength && body.allSatisfy(Self.alphabet.contains))
      || (body.count == 36 && UUID(uuidString: String(body)) != nil) else { return nil }
    self.value = value
  }

  /// Admission and worker identity require a native spelling, unlike history reads.
  public static func native(_ value: String) -> DispatchID? {
    guard let parsed = DispatchID(value), !parsed.isLegacy else { return nil }
    return parsed
  }

  /// UUID spellings are history identifiers only; every write boundary refuses them.
  public var isLegacy: Bool {
    value.count == Self.prefix.count + 36
  }

  /// A fresh id from a generator: time-ordered, so listings sort by creation.
  public init(minting generator: inout some RandomNumberGenerator, at time: UInt64) {
    let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    var body = ""
    var stamp = time
    for _ in 0 ..< 10 {
      body = String(letters[Int(stamp % 32)]) + body
      stamp /= 32
    }
    for _ in 0 ..< 16 {
      body.append(letters[Int(generator.next() % 32)])
    }
    value = Self.prefix + body
  }

  public var description: String {
    value
  }

  /// When cowork minted this id, from the stamp the spelling carries. The id
  /// names the directory, so this is the one time about a dispatch that cannot
  /// be changed by editing a file inside it. Nil for a historical UUID.
  public var mintedAt: Date? {
    guard !isLegacy else { return nil }
    let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    var stamp: UInt64 = 0
    for character in value.dropFirst(Self.prefix.count).prefix(10) {
      guard let digit = letters.firstIndex(of: character) else { return nil }
      stamp = stamp * 32 + UInt64(digit)
    }
    return Date(timeIntervalSince1970: Double(stamp) / 1000)
  }

  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    guard let id = DispatchID(text) else {
      throw DecodingError.dataCorrupted(.init(
        codingPath: decoder.codingPath, debugDescription: "not a dispatch id: \(text)",
      ))
    }
    self = id
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(value)
  }
}
