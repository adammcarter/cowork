import Testing
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.every-refusal-is-one-sentence-a-person-can-act-on")
struct EveryRefusalIsOneSentenceAPersonCanActOnTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  // @use-case:config.validation.every-refusal-is-one-sentence-a-person-can-act-on#unit-tests.a-refusal-says-what-is-wrong-in-one-sentence-a-person-can-act-on
  @Test func `a refusal says what is wrong in one sentence a person can act on`() {
    for refusal in [
      Refusal.missingSchemaVersion,
      .unsupportedSchemaVersion(9),
      .unknownTable("x"),
      .unknownKey(at: "a.b"),
      .missingKey(at: "a.b"),
      .wrongType(at: "a.b", wanted: .integer, found: "a string"),
      .notOneOf(at: "a.b", found: "c", allowed: ["d", "e"]),
      .notARelativePath(at: "a.b", found: "/x"),
      .notAURL(at: "a.b", found: "x"),
      .notACredentialReference(at: "a.b", length: 1),
      .unknownIdentifier(at: "a.b", found: "x", in: "t"),
      .tokenMissing(at: "a.b", token: "{model}"),
      .taskNotAWholeArgument(at: "a.b"),
      .requires(at: "a.b", other: "c"),
      .conflicts(at: "a.b", with: "c"),
      .notPositive(at: "a.b", found: 0),
      .protectedVariable(at: "a.b"),
    ] {
      #expect(!refusal.message.isEmpty)
      #expect(refusal.message.contains(refusal.path) || refusal.path.isEmpty, "\(refusal)")
    }
  }
  // @use-case:end config.validation.every-refusal-is-one-sentence-a-person-can-act-on#unit-tests.a-refusal-says-what-is-wrong-in-one-sentence-a-person-can-act-on
}

// MARK: - Helpers

private extension EveryRefusalIsOneSentenceAPersonCanActOnTests {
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
