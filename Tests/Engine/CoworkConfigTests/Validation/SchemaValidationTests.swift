import Testing
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
struct SchemaValidationTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  // MARK: The whole file

  @Test func `a minimal valid document has nothing to refuse`() {
    #expect(refusals(minimal).isEmpty)
  }

  @Test func `a file without a schema line is refused, first`() {
    #expect(refusals(["single": .table(["needed": .string("x")])]).first == .missingSchemaVersion)
  }

  @Test func `a schema line that is not an integer is refused`() {
    var document = minimal
    document["schema"] = .string("1")
    #expect(refusals(document).contains(.wrongType(
      at: "schema",
      wanted: .integer,
      found: "a string",
    )))
  }

  @Test func `a table this schema does not know is refused by name`() {
    var document = minimal
    document["nowhere"] = .table([:])
    #expect(refusals(document) == [.unknownTable("nowhere")])
  }

  @Test func `a top-level key that is not a table and not schema is refused by name`() {
    var document = minimal
    document["stray"] = .string("x")
    #expect(refusals(document) == [.unknownKey(at: "stray")])
  }

  @Test func `a single table must be a table`() {
    var document = minimal
    document["single"] = .string("x")
    #expect(refusals(document).contains(.wrongType(
      at: "single",
      wanted: .table(of: .string),
      found: "a string",
    )))
  }

  @Test func `a missing single table with required keys is a missing key, not a missing table`() {
    #expect(refusals(["schema": .integer(1)]) == [.missingKey(at: "single.needed")])
  }

  // MARK: Keys

  @Test func `a required key that is absent is refused by its path`() {
    var document = minimal
    document["single"] = .table([:])
    #expect(refusals(document) == [.missingKey(at: "single.needed")])
  }

  @Test func `an unknown key in a table is refused by its path`() {
    #expect(refusals(single(["typo": .string("x")])) == [.unknownKey(at: "single.typo")])
  }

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

  @Test func `a spelling outside the closed set is refused with the set`() {
    #expect(
      refusals(single(["spelling": .string("three")]))
        == [.notOneOf(at: "single.spelling", found: "three", allowed: ["one", "two"])],
    )
    #expect(refusals(single(["spelling": .string("two")])).isEmpty)
  }

  @Test(arguments: ["/abs/file", "file", "a/b/c", "./x/y", "../x/y", "x/..", "x/", "/", ""])
  func `a relative path is exactly one directory and one file`(text: String) {
    #expect(refusals(single(["inside": .string(text)])) == [.notARelativePath(
      at: "single.inside",
      found: text,
    )])
  }

  @Test func `a relative path of one directory and one file is accepted`() {
    #expect(refusals(single(["inside": .string(".grok/config.toml")])).isEmpty)
  }

  @Test(arguments: ["ftp://x", "localhost:8080", "http://", "", "not a url"])
  func `a url must be http or https with a host`(text: String) {
    #expect(refusals(single(["origin": .string(text)])) == [.notAURL(
      at: "single.origin",
      found: text,
    )])
  }

  @Test(arguments: ["http://192.168.64.1:8062", "https://api.example.com", "https://x/base"])
  func `an http or https url is accepted`(text: String) {
    #expect(refusals(single(["origin": .string(text)])).isEmpty)
  }

  @Test(arguments: ["sk-live-1234", "env:", "env:lower", "env:1ABC", "file:/x", "ENV:NAME", ""])
  func `a credential must be a reference to an upper snake case variable`(text: String) {
    #expect(
      refusals(single(["secret": .string(text)]))
        == [.notACredentialReference(at: "single.secret", found: text)],
    )
  }

  @Test func `a credential reference to a variable is accepted`() {
    #expect(refusals(single(["secret": .string("env:NVIDIA_API_KEY")])).isEmpty)
  }

  @Test func `identifiers must name rows declared in the referenced table`() {
    var document = single(["rows": .array([.string("a"), .string("zz")])])
    document["family"] = .table(["a": .table(["top": .string("t")])])
    #expect(refusals(document) == [.unknownIdentifier(
      at: "single.rows",
      found: "zz",
      in: "family",
    )])
  }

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

  // MARK: Keyed tables and subtables

  @Test func `every row of a keyed table is validated under its own name`() {
    var document = minimal
    document["family"] = .table([
      "good": .table(["top": .string("t")]),
      "bad": .table([:]),
    ])
    #expect(refusals(document) == [.missingKey(at: "family.bad.top")])
  }

  @Test func `a row that is not a table is refused by name`() {
    var document = minimal
    document["family"] = .table(["odd": .string("x")])
    #expect(refusals(document) == [.wrongType(
      at: "family.odd",
      wanted: .table(of: .string),
      found: "a string",
    )])
  }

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

  @Test func `every fault is reported, not only the first`() {
    var document = single(["typo": .string("x"), "number": .string("7")])
    document["nowhere"] = .table([:])
    #expect(refusals(document).count == 3)
  }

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
      .notACredentialReference(at: "a.b", found: "x"),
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
}

// MARK: - Helpers

private extension SchemaValidationTests {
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
        "family", kind: .keyed,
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
