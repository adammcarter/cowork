import CoworkToolKit
internal import MCP

extension Value {
  /// cowork's JSON as the SDK's value, case for case and never through an
  /// encoder: decoding would turn an integral double into an integer and drop
  /// the sign of -0. `display` leaves as the plain string it already encodes
  /// as; the SDK has no case for "already escaped", and the wire has no way to
  /// say it either.
  init(json: JSON) {
    switch json {
    case .null:
      self = .null
    case let .bool(value):
      self = .bool(value)
    case let .integer(value):
      self = .int(Int(value))
    case let .number(value):
      self = .double(value)
    case let .string(value), let .display(value):
      self = .string(value)
    case let .array(values):
      self = .array(values.map(Value.init(json:)))
    case let .object(members):
      self = .object(members.mapValues(Value.init(json:)))
    }
  }
}
