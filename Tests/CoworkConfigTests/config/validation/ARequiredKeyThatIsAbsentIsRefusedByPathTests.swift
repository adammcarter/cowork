import Testing
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.a-required-key-that-is-absent-is-refused-by-path")
struct ARequiredKeyThatIsAbsentIsRefusedByPathTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  // @use-case:config.validation.a-required-key-that-is-absent-is-refused-by-path#unit-tests.a-single-table-must-be-a-table
  @Test func `a single table must be a table`() {
    var document = minimal
    document["single"] = .string("x")
    #expect(refusals(document).contains(.wrongType(
      at: "single",
      wanted: .table(of: .string),
      found: "a string",
    )))
  }

  // @use-case:end config.validation.a-required-key-that-is-absent-is-refused-by-path#unit-tests.a-single-table-must-be-a-table

  // @use-case:config.validation.a-required-key-that-is-absent-is-refused-by-path#unit-tests.a-missing-single-table-with-required-keys-is-a-missing-key-not-a-missing-table
  @Test func `a missing single table with required keys is a missing key, not a missing table`() {
    #expect(refusals(["schema": .integer(1)]) == [.missingKey(at: "single.needed")])
  }

  // @use-case:end config.validation.a-required-key-that-is-absent-is-refused-by-path#unit-tests.a-missing-single-table-with-required-keys-is-a-missing-key-not-a-missing-table

  // @use-case:config.validation.a-required-key-that-is-absent-is-refused-by-path#unit-tests.a-required-key-that-is-absent-is-refused-by-its-path
  @Test func `a required key that is absent is refused by its path`() {
    var document = minimal
    document["single"] = .table([:])
    #expect(refusals(document) == [.missingKey(at: "single.needed")])
  }
  // @use-case:end config.validation.a-required-key-that-is-absent-is-refused-by-path#unit-tests.a-required-key-that-is-absent-is-refused-by-its-path
}

// MARK: - Helpers

private extension ARequiredKeyThatIsAbsentIsRefusedByPathTests {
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
