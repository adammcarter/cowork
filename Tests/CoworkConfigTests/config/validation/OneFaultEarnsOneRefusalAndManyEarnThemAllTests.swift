import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.one-fault-earns-one-refusal-and-many-earn-them-all")
struct OneFaultEarnsOneRefusalAndManyEarnThemAllTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  /// A key chosen to break: its full path, the table it sits in, and itself.

  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.every-fault-is-reported-not-only-the-first
  @Test func `every fault is reported, not only the first`() {
    var document = single(["typo": .string("x"), "number": .string("7")])
    document["nowhere"] = .table([:])
    #expect(refusals(document).count == 3)
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.every-fault-is-reported-not-only-the-first

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.removing-one-required-key-is-exactly-one-missing-key-refusal
  @Test(arguments: Seeds.property)
  func `removing one required key is exactly one missing-key refusal`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    guard let pick = Self.someRequiredKey(in: schema, document: document, seed: seed)
    else { return }
    document.removingKey(pick.key, from: pick.table)
    #expect(schema.refusals(in: document) == [.missingKey(at: pick.path)], "seed \(seed)")
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.removing-one-required-key-is-exactly-one-missing-key-refusal

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.adding-one-unknown-key-is-exactly-one-unknown-key-refusal
  @Test(arguments: Seeds.property)
  func `adding one unknown key is exactly one unknown-key refusal`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    guard let (tablePath, _) = Self.someTable(in: document, seed: seed) else { return }
    document.setting(["intruder"], to: .string("x"), in: tablePath)
    #expect(
      schema.refusals(in: document) == [.unknownKey(at: "\(tablePath).intruder")],
      "seed \(seed)",
    )
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.adding-one-unknown-key-is-exactly-one-unknown-key-refusal

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.breaking-one-value-is-exactly-one-refusal-at-that-path
  @Test(arguments: Seeds.property)
  func `breaking one value is exactly one refusal at that path`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    guard let pick = Self.somePresentKey(in: schema, document: document, seed: seed) else { return }
    let (broken, expected) = generator.breakingValue(for: pick.key.type, at: pick.path)
    document.setting(
      pick.key.name.split(separator: ".").map(String.init),
      to: broken,
      in: pick.table,
    )
    #expect(schema.refusals(in: document) == [expected], "seed \(seed)")
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.breaking-one-value-is-exactly-one-refusal-at-that-path

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.an-unknown-table-is-exactly-one-refusal
  @Test(arguments: Seeds.property)
  func `an unknown table is exactly one refusal`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    document["zzz"] = .table([:])
    #expect(schema.refusals(in: document) == [.unknownTable("zzz")], "seed \(seed)")
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.an-unknown-table-is-exactly-one-refusal

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.several-faults-are-all-reported-once-each
  @Test(arguments: Seeds.property)
  func `several faults are all reported, once each`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    guard let (tablePath, _) = Self.someTable(in: document, seed: seed) else { return }
    document.setting(["intruder"], to: .string("x"), in: tablePath)
    document["zzz"] = .table([:])
    document["yyy"] = .integer(1)
    let refusals = schema.refusals(in: document)
    #expect(refusals.count == 3, "seed \(seed): \(refusals)")
    #expect(Set(refusals.map(\.path)).count == 3, "seed \(seed)")
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.several-faults-are-all-reported-once-each

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.a-hostile-string-as-a-value-is-judged-never-crashed-on
  @Test(arguments: Hostile.strings)
  func `a hostile string as a value is judged, never crashed on`(text: String) {
    var generator = SchemaGenerator(seed: 1)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    guard let pick = Self.somePresentKey(in: schema, document: document, seed: 1) else { return }
    document.setting(
      pick.key.name.split(separator: ".").map(String.init),
      to: .string(text),
      in: pick.table,
    )
    _ = schema.refusals(in: document)
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.a-hostile-string-as-a-value-is-judged-never-crashed-on

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.a-hostile-string-as-a-key-or-row-id-is-refused-by-name-never-crashed-on
  @Test(arguments: Hostile.strings)
  func `a hostile string as a key or row id is refused by name, never crashed on`(text: String) {
    var generator = SchemaGenerator(seed: 2)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    guard let (tablePath, _) = Self.someTable(in: document, seed: 2) else { return }
    document.setting([text], to: .string("x"), in: tablePath)
    let refusals = schema.refusals(in: document)
    #expect(refusals.contains { $0.path.hasSuffix(text) }, "\(text.debugDescription)")
    for refusal in refusals {
      #expect(!refusal.message.isEmpty)
    }
  }

  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.a-hostile-string-as-a-key-or-row-id-is-refused-by-name-never-crashed-on

  // @use-case:config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.a-thousand-faults-are-all-reported
  @Test(.soak) func `a thousand faults are all reported`() throws {
    var text = "schema = 1\n"
    for row in 0 ..< 1000 {
      text += "\n[cli.row\(row)]\nexecutable = \(row)\n"
    }
    let document = try reader.read(text)
    let refusals = KnownSchemas.shipped.refusals(in: document)
    // Each row: executable wrong type, plus five required keys missing.
    #expect(refusals.count == 6000)
  }
  // @use-case:end config.validation.one-fault-earns-one-refusal-and-many-earn-them-all#unit-tests.a-thousand-faults-are-all-reported
}

// MARK: - Helpers

private extension OneFaultEarnsOneRefusalAndManyEarnThemAllTests {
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

  struct Pick {
    let path: String
    let table: String
    let key: any KeyDescribing
  }

  /// A table path in the document (`single1` or `keyed0.row1`) chosen by seed.
  static func someTable(
    in document: [String: ConfigValue],
    seed: UInt64,
  ) -> (String, [String: ConfigValue])? {
    var paths: [(String, [String: ConfigValue])] = []
    for (name, value) in document.sorted(by: { $0.key < $1.key }) where name != "schema" {
      guard let entries = value.table else { continue }
      if name.hasPrefix("keyed") {
        for (id, row) in entries.sorted(by: { $0.key < $1.key }) {
          if let rowEntries = row.table {
            paths.append(("\(name).\(id)", rowEntries))
          }
        }
      } else {
        paths.append((name, entries))
      }
    }
    guard !paths.isEmpty else { return nil }
    return paths[Int(seed % UInt64(paths.count))]
  }

  /// A key present in some table of the document, with its full path.
  static func somePresentKey(
    in schema: GeneratedSchema, document: [String: ConfigValue], seed: UInt64,
  ) -> Pick? {
    someKey(in: schema, document: document, seed: seed) { _, present in present }
  }

  static func someRequiredKey(
    in schema: GeneratedSchema, document: [String: ConfigValue], seed: UInt64,
  ) -> Pick? {
    someKey(in: schema, document: document, seed: seed) { key, _ in key.requirement == .required }
  }

  private static func someKey(
    in schema: GeneratedSchema,
    document: [String: ConfigValue],
    seed: UInt64,
    where accept: (any KeyDescribing, Bool) -> Bool,
  ) -> Pick? {
    var found: [Pick] = []
    for table in schema.tables {
      let tablePaths: [(String, [String: ConfigValue])] =
        if table.kind == .keyed {
          (document[table.name]?.table ?? [:]).sorted(by: { $0.key < $1.key })
            .compactMap { id, row in row.table.map { ("\(table.name).\(id)", $0) } }
        } else {
          [(table.name, document[table.name]?.table ?? [:])]
        }
      for (path, entries) in tablePaths {
        for key in table.keys {
          let segments = key.name.split(separator: ".").map(String.init)
          let present = ConfigValue.table(entries).value(at: segments) != nil
          if accept(key, present) {
            found.append(Pick(path: "\(path).\(key.name)", table: path, key: key))
          }
        }
      }
    }
    guard !found.isEmpty else { return nil }
    return found[Int(seed % UInt64(found.count))]
  }
}
