//: @use-case:config.schema.version_one_names_its_tables_and_its_one_top_level_key
import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.version_one_names_its_tables_and_its_one_top_level_key")
struct VersionOneNamesItsTablesAndItsOneTopLevelKeyTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  @Test func `version one is version one`() {
    #expect(schema.version == 1)
  }

  @Test func `the version key is the one top-level key, required, an integer`() {
    #expect(schema.topLevelKeys.map(\.name) == ["schema"])
    #expect(schema.topLevelKeys[0].type == .integer)
    #expect(schema.topLevelKeys[0].requirement == .required)
  }

  @Test func `the top-level tables are exactly these`() {
    #expect(
      schema.tables.map(\.name) == [
        "general", "provider", "cli", "mcp", "profile", "retention", "roles",
      ],
    )
  }

  @Test func `provider, cli and mcp are keyed by an id the user chooses`() {
    #expect(schema.table("provider")?.kind == .keyed)
    #expect(schema.table("cli")?.kind == .keyed)
    #expect(schema.table("mcp")?.kind == .keyed)
    #expect(schema.table("general")?.kind == .single)
    #expect(schema.table("retention")?.kind == .single)
  }
}

//: @use-case:end config.schema.version_one_names_its_tables_and_its_one_top_level_key
