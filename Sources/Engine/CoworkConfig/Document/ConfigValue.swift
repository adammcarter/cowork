/// One value read from the file, in the five shapes a configuration may hold.
///
/// This is the package's own tree, not the TOML library's. Validation and every
/// later reader work on this, so the library can be replaced behind
/// `DocumentReading` without anything else noticing.
public indirect enum ConfigValue: Equatable, Sendable, Decodable {
  case string(String)
  case integer(Int)
  case boolean(Bool)
  case array([ConfigValue])
  case table([String: ConfigValue])

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(Bool.self) {
      self = .boolean(value)
    } else if let value = try? container.decode(Int.self) {
      self = .integer(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([ConfigValue].self) {
      self = .array(value)
    } else if let value = try? container.decode([String: ConfigValue].self) {
      self = .table(value)
    } else {
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "not a string, integer, boolean, array or table",
      )
    }
  }
}

public extension ConfigValue {
  var string: String? {
    if case let .string(value) = self {
      value
    } else {
      nil
    }
  }

  var integer: Int? {
    if case let .integer(value) = self {
      value
    } else {
      nil
    }
  }

  /// Whether this is a boolean at all; the value itself is read by pattern match.
  var isBoolean: Bool {
    if case .boolean = self {
      return true
    }
    return false
  }

  var array: [ConfigValue]? {
    if case let .array(value) = self {
      value
    } else {
      nil
    }
  }

  var table: [String: ConfigValue]? {
    if case let .table(value) = self {
      value
    } else {
      nil
    }
  }

  /// What this is, in the words a refusal uses: "a string", "an integer".
  var described: String {
    switch self {
    case .string: "a string"
    case .integer: "an integer"
    case .boolean: "a boolean"
    case .array: "an array"
    case .table: "a table"
    }
  }
}
