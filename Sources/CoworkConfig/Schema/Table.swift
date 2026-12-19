/// The plain value a schema declaration writes its tables with.
public struct Table: TableDescribing {
  public let name: String
  public let kind: TableKind
  public let keys: [any KeyDescribing]
  public let subtables: [any TableDescribing]

  public init(
    _ name: String,
    kind: TableKind = .single,
    keys: [any KeyDescribing],
    subtables: [any TableDescribing] = [],
  ) {
    self.name = name
    self.kind = kind
    self.keys = keys
    self.subtables = subtables
  }
}
