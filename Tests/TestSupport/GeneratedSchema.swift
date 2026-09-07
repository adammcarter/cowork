import CoworkConfig

public struct GeneratedSchema: SchemaDescribing {
  public let version = 1
  public let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
  public let tables: [any TableDescribing]

  public init(tables: [Table]) {
    self.tables = tables
  }
}
