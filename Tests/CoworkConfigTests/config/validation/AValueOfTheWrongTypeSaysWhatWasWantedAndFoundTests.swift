import Testing
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.a-value-of-the-wrong-type-says-what-was-wanted-and-found")
struct AValueOfTheWrongTypeSaysWhatWasWantedAndFoundTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  // @use-case:config.validation.a-value-of-the-wrong-type-says-what-was-wanted-and-found#unit-tests.a-value-of-the-wrong-type-is-refused-with-what-was-wanted-and-what-was-found
  @Test(arguments: [
    ("number", ConfigValue.string("7"), ValueType.integer, "a string"),
    ("flag", .string("true"), .boolean, "a string"),
    ("needed", .integer(1), .string, "an integer"),
    ("list", .string("a"), .stringList, "a string"),
    ("list", .array([.integer(1)]), .stringList, "an array holding an integer"),
    ("env", .string("A=1"), .table(of: .string), "a string"),
    ("env", .table(["A": .integer(1)]), .table(of: .string), "a table holding an integer"),
    ("lists", .table(["a": .string("x")]), .table(of: .stringList), "a table holding a string"),
    ("where", .integer(1), .path, "an integer"),
  ])
  func `a value of the wrong type is refused with what was wanted and what was found`(
    key: String, value: ConfigValue, wanted: ValueType, found: String,
  ) {
    #expect(
      refusals(single([key: value])) == [.wrongType(
        at: "single.\(key)",
        wanted: wanted,
        found: found,
      )],
    )
  }
  // @use-case:end config.validation.a-value-of-the-wrong-type-says-what-was-wanted-and-found#unit-tests.a-value-of-the-wrong-type-is-refused-with-what-was-wanted-and-what-was-found
}

// MARK: - Helpers

private extension AValueOfTheWrongTypeSaysWhatWasWantedAndFoundTests {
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
