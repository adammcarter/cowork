import CoworkToolKit
internal import MCP

extension JSON {
  /// The SDK's value as cowork's JSON, case for case. Total: the SDK's seven
  /// cases are the JSON data model, and every one has a cowork case. A string
  /// always comes back as `.string`, never `.display`, because nothing from
  /// the wire has been escaped by cowork yet.
  init(value: MCP.Value) {
    switch value {
    case .null:
      self = .null
    case let .bool(value):
      self = .bool(value)
    case let .int(value):
      self = .integer(Int64(value))
    case let .double(value):
      self = .number(value)
    case let .string(value):
      self = .string(value)
    case let .array(values):
      self = .array(values.map(JSON.init(value:)))
    case let .object(members):
      self = .object(members.mapValues(JSON.init(value:)))
    }
  }
}
