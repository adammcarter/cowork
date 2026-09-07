/// The plain value a schema declaration writes its keys with.
public struct Key: KeyDescribing {
  public let name: String
  public let type: ValueType
  public let requirement: Requirement
  public let since: Int
  public let meaning: String

  public init(
    _ name: String,
    _ type: ValueType,
    _ requirement: Requirement = .optional(default: nil),
    since: Int = 1,
    meaning: String,
  ) {
    self.name = name
    self.type = type
    self.requirement = requirement
    self.since = since
    self.meaning = meaning
  }
}
