import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.version-one-names-its-tables-and-its-one-top-level-key")
struct VersionOneNamesItsTablesAndItsOneTopLevelKeyTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  // @use-case:config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.version-one-is-version-one
  @Test func `version one is version one`() {
    #expect(schema.version == 1)
  }

  // @use-case:end config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.version-one-is-version-one

  // @use-case:config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.the-version-key-is-the-one-top-level-key-required-an-integer
  @Test func `the version key is the one top-level key, required, an integer`() {
    #expect(schema.topLevelKeys.map(\.name) == ["schema"])
    #expect(schema.topLevelKeys[0].type == .integer)
    #expect(schema.topLevelKeys[0].requirement == .required)
  }

  // @use-case:end config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.the-version-key-is-the-one-top-level-key-required-an-integer

  // @use-case:config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.the-top-level-tables-are-exactly-these
  @Test func `the top-level tables are exactly these`() {
    #expect(
      schema.tables.map(\.name) == [
        "general", "provider", "cli", "mcp", "profile", "retention", "roles",
      ],
    )
  }

  // @use-case:end config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.the-top-level-tables-are-exactly-these

  // @use-case:config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.provider-cli-and-mcp-are-keyed-by-an-id-the-user-chooses
  @Test func `provider, cli and mcp are keyed by an id the user chooses`() {
    #expect(schema.table("provider")?.kind == .keyed)
    #expect(schema.table("cli")?.kind == .keyed)
    #expect(schema.table("mcp")?.kind == .keyed)
    #expect(schema.table("general")?.kind == .single)
    #expect(schema.table("retention")?.kind == .single)
  }
  // @use-case:end config.schema.version-one-names-its-tables-and-its-one-top-level-key#unit-tests.provider-cli-and-mcp-are-keyed-by-an-id-the-user-chooses
}
