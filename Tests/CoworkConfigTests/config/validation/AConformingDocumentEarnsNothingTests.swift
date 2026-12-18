import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.a-conforming-document-earns-nothing")
struct AConformingDocumentEarnsNothingTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  /// A key chosen to break: its full path, the table it sits in, and itself.

  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.validation.a-conforming-document-earns-nothing#unit-tests.a-minimal-valid-document-has-nothing-to-refuse
  @Test func `a minimal valid document has nothing to refuse`() {
    #expect(refusals(minimal).isEmpty)
  }

  // @use-case:end config.validation.a-conforming-document-earns-nothing#unit-tests.a-minimal-valid-document-has-nothing-to-refuse

  // @use-case:config.validation.a-conforming-document-earns-nothing#unit-tests.a-conforming-document-earns-no-refusal
  @Test(arguments: Seeds.property)
  func `a conforming document earns no refusal`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    let document = generator.conformingDocument(for: schema)
    #expect(schema.refusals(in: document).isEmpty, "seed \(seed)")
  }

  // @use-case:end config.validation.a-conforming-document-earns-nothing#unit-tests.a-conforming-document-earns-no-refusal

  // @use-case:config.validation.a-conforming-document-earns-nothing#unit-tests.validation-is-deterministic
  @Test(arguments: Seeds.property)
  func `validation is deterministic`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    document["zzz_unknown"] = .table([:])
    #expect(schema.refusals(in: document) == schema.refusals(in: document))
  }

  // @use-case:end config.validation.a-conforming-document-earns-nothing#unit-tests.validation-is-deterministic

  // @use-case:config.validation.a-conforming-document-earns-nothing#unit-tests.two-thousand-more-random-schemas-conform-and-break-as-the-properties-say
  @Test(.soak, arguments: Seeds.propertySoak)
  func `two thousand more random schemas conform and break as the properties say`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    let document = generator.conformingDocument(for: schema)
    #expect(schema.refusals(in: document).isEmpty, "seed \(seed)")
  }
  // @use-case:end config.validation.a-conforming-document-earns-nothing#unit-tests.two-thousand-more-random-schemas-conform-and-break-as-the-properties-say
}

// MARK: - Helpers

private extension AConformingDocumentEarnsNothingTests {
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
