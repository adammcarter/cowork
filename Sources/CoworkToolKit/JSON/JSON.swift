import Foundation

/// The value at the MCP boundary; integers retain their full signed precision.
public enum JSON: Sendable, Equatable, Codable {
  case object([String: JSON])
  case array([JSON])
  case string(String)
  /// A string a `RenderedField` has ALREADY escaped, bounded and framed.
  ///
  /// Its own case rather than a remembered convention: `Excerpt` renders every
  /// `.string` it walks, and a display value carried as one would be escaped a
  /// second time — the renderer's own frame would arrive as `\u{2068}`. Nothing
  /// decoded from the wire is ever this case; it exists only between a renderer
  /// and `Excerpt`, and encodes as the plain string it already is.
  case display(String)
  case integer(Int64)
  case number(Double)
  case bool(Bool)
  case null

  public var object: [String: JSON]? {
    if case let .object(value) = self {
      value
    } else {
      nil
    }
  }

  public var array: [JSON]? {
    if case let .array(value) = self {
      value
    } else {
      nil
    }
  }

  public var string: String? {
    switch self {
    case let .string(value), let .display(value): value
    default: nil
    }
  }

  // swiftlint:disable discouraged_optional_boolean
  /// The Bool, or nil when this is not one. Absence and `false` are different
  /// answers: a hint a tool never declared is not a hint it declared false,
  /// and a caller checking whether the field is there needs to tell them
  /// apart. That is what the optional is for here.
  public var boolean: Bool? {
    if case let .bool(value) = self {
      value
    } else {
      nil
    }
  }

  // swiftlint:enable discouraged_optional_boolean

  public var integer: Int64? {
    if case let .integer(value) = self {
      value
    } else {
      nil
    }
  }

  public var double: Double? {
    switch self {
    case let .integer(value): Double(value)
    case let .number(value): value
    default: nil
    }
  }

  public subscript(key: String) -> JSON {
    object?[key] ?? .null
  }

  public subscript(index: Int) -> JSON {
    guard let array, array.indices.contains(index) else { return .null }
    return array[index]
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Int64.self) {
      self = .integer(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([JSON].self) {
      self = .array(value)
    } else {
      self = try .object(container.decode([String: JSON].self))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case let .object(value): try container.encode(value)
    case let .array(value): try container.encode(value)
    case let .string(value), let .display(value): try container.encode(value)
    case let .integer(value): try container.encode(value)
    case let .number(value): try container.encode(value)
    case let .bool(value): try container.encode(value)
    case .null: try container.encodeNil()
    }
  }

  public func bytes() throws -> [UInt8] {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try Array(encoder.encode(self))
  }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
  ExpressibleByBooleanLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral,
  ExpressibleByDictionaryLiteral
{
  public init(stringLiteral value: String) {
    self = .string(value)
  }

  public init(integerLiteral value: Int64) {
    self = .integer(value)
  }

  public init(booleanLiteral value: Bool) {
    self = .bool(value)
  }

  public init(nilLiteral: ()) {
    self = .null
  }

  public init(arrayLiteral elements: JSON...) {
    self = .array(elements)
  }

  public init(dictionaryLiteral elements: (String, JSON)...) {
    self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
  }
}
