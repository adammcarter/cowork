import Testing
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.unknown-tables-and-keys-are-refused-by-name")
struct UnknownTablesAndKeysAreRefusedByNameTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  // @use-case:config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-table-this-schema-does-not-know-is-refused-by-name
  @Test func `a table this schema does not know is refused by name`() {
    var document = minimal
    document["nowhere"] = .table([:])
    #expect(refusals(document) == [.unknownTable("nowhere")])
  }

  // @use-case:end config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-table-this-schema-does-not-know-is-refused-by-name

  // @use-case:config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-top-level-key-that-is-not-a-table-and-not-schema-is-refused-by-name
  @Test func `a top-level key that is not a table and not schema is refused by name`() {
    var document = minimal
    document["stray"] = .string("x")
    #expect(refusals(document) == [.unknownKey(at: "stray")])
  }

  // @use-case:end config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-top-level-key-that-is-not-a-table-and-not-schema-is-refused-by-name

  // @use-case:config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.an-unknown-key-in-a-table-is-refused-by-its-path
  @Test func `an unknown key in a table is refused by its path`() {
    #expect(refusals(single(["typo": .string("x")])) == [.unknownKey(at: "single.typo")])
  }

  // @use-case:end config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.an-unknown-key-in-a-table-is-refused-by-its-path

  // @use-case:config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-dotted-key-is-read-through-the-nested-table-toml-makes-of-it
  @Test func `a dotted key is read through the nested table TOML makes of it`() {
    #expect(refusals(single(["dotted": .table(["name": .string("x")])])).isEmpty)
    #expect(
      refusals(single(["dotted": .table(["name": .integer(1)])]))
        == [.wrongType(at: "single.dotted.name", wanted: .string, found: "an integer")],
    )
    #expect(
      refusals(single(["dotted": .table(["other": .string("x")])])) ==
        [.unknownKey(at: "single.dotted.other")],
    )
  }

  // @use-case:end config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-dotted-key-is-read-through-the-nested-table-toml-makes-of-it

  // @use-case:config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-subtable-is-validated-beneath-its-row-and-an-unknown-one-is-refused
  @Test func `a subtable is validated beneath its row, and an unknown one is refused`() {
    var document = minimal
    document["family"] = .table([
      "r": .table([
        "top": .string("t"),
        "inner": .table(["deep": .string("no")]),
        "stray": .table([:]),
      ]),
    ])
    #expect(
      refusals(document).sorted(by: { $0.path < $1.path }) == [
        .wrongType(at: "family.r.inner.deep", wanted: .integer, found: "a string"),
        .unknownKey(at: "family.r.stray"),
      ],
    )
  }
  // @use-case:end config.validation.unknown-tables-and-keys-are-refused-by-name#unit-tests.a-subtable-is-validated-beneath-its-row-and-an-unknown-one-is-refused
}

// MARK: - Helpers

private extension UnknownTablesAndKeysAreRefusedByNameTests {
  /// A schema with one of each kind of thing, for the rules that need a target.
  struct Fixture: SchemaDescribing {
    let version = 1
    let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
    let tables: [any TableDescribing] = [
      Table("single", keys: [
        Key("needed", .string, .required, meaning: "m"),
        Key("number", .integer, meaning: "m"),
        Key("flag", .boolean, meaning: "m"),
        Key("spelling", .oneOf(["one", "two"]), .optional(default: "one"), meaning: "m"),
        Key("list", .stringList, meaning: "m"),
        Key("env", .table(of: .string), meaning: "m"),
        Key("lists", .table(of: .stringList), meaning: "m"),
        Key("where", .path, meaning: "m"),
        Key("inside", .relativePath, meaning: "m"),
        Key("origin", .url, meaning: "m"),
        Key("secret", .credentialReference, meaning: "m"),
        Key("rows", .identifiers(in: "family"), meaning: "m"),
        Key("dotted.name", .string, meaning: "m"),
      ]),
      Table(
        "family",
        kind: .keyed,
        keys: [Key("top", .string, .required, meaning: "m")],
        subtables: [Table("inner", keys: [Key("deep", .integer, meaning: "m")])],
      ),
    ]
  }

  private func refusals(_ document: [String: ConfigValue]) -> [Refusal] {
    schema.refusals(in: document)
  }

  private func single(_ extra: [String: ConfigValue]) -> [String: ConfigValue] {
    var document = minimal
    var table = extra
    if table["needed"] == nil {
      table["needed"] = .string("x")
    }
    document["single"] = .table(table)
    return document
  }
}
