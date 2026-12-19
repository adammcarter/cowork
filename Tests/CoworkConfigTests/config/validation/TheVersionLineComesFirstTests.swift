import Testing
import TestSupport
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.the-version-line-comes-first")
struct TheVersionLineComesFirstTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  let known = KnownSchemas([Old(), New()])

  // @use-case:config.validation.the-version-line-comes-first#unit-tests.a-file-without-a-schema-line-is-refused-first
  @Test func `a file without a schema line is refused, first`() {
    #expect(refusals(["single": .table(["needed": .string("x")])]).first == .missingSchemaVersion)
  }

  // @use-case:end config.validation.the-version-line-comes-first#unit-tests.a-file-without-a-schema-line-is-refused-first

  // @use-case:config.validation.the-version-line-comes-first#unit-tests.a-schema-line-that-is-not-an-integer-is-refused
  @Test func `a schema line that is not an integer is refused`() {
    var document = minimal
    document["schema"] = .string("1")
    #expect(refusals(document).contains(.wrongType(
      at: "schema",
      wanted: .integer,
      found: "a string",
    )))
  }

  // @use-case:end config.validation.the-version-line-comes-first#unit-tests.a-schema-line-that-is-not-an-integer-is-refused

  // @use-case:config.validation.the-version-line-comes-first#unit-tests.a-document-with-no-version-is-refused-and-nothing-else-is-said
  @Test func `a document with no version is refused, and nothing else is said`() {
    #expect(known.refusals(in: ["a": .table([:])]) == [.missingSchemaVersion])
    #expect(known.refusals(in: ["schema": .string("1")]) == [.missingSchemaVersion])
  }

  // @use-case:end config.validation.the-version-line-comes-first#unit-tests.a-document-with-no-version-is-refused-and-nothing-else-is-said

  // @use-case:config.validation.the-version-line-comes-first#unit-tests.the-loader-refuses-a-file-with-no-version-line-and-nothing-else
  @Test func `the loader refuses a file with no version line, and nothing else`() {
    let outcome = V1Loader().load(["zzz": .table([:])])
    #expect(outcome.configuration == nil)
    #expect(outcome.refusals == [.missingSchemaVersion])
  }
  // @use-case:end config.validation.the-version-line-comes-first#unit-tests.the-loader-refuses-a-file-with-no-version-line-and-nothing-else
}

// MARK: - Helpers

private extension TheVersionLineComesFirstTests {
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

  struct Old: SchemaDescribing {
    let version = 1
    let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
    let tables: [any TableDescribing] = [Table("a", keys: [Key("x", .string, meaning: "m")])]
  }

  struct New: SchemaDescribing {
    let version = 2
    let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
    let tables: [any TableDescribing] = [Table("b", keys: [Key("y", .string, meaning: "m")])]
  }
}
