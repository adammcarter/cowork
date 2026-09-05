import Testing
import TestSupport
@testable import CoworkConfig

/// The rules hold for schemas nobody wrote. Each case builds a random schema and
/// a document that conforms, then breaks the document in exactly one way; the
/// validator must report that one fault at that one path, and nothing else.
/// Seeds are the case arguments, so a failure names the seed that reproduces it.
struct SchemaValidationPropertyTests {
  @Test(arguments: Seeds.property)
  func `a conforming document earns no refusal`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    let document = generator.conformingDocument(for: schema)
    #expect(schema.refusals(in: document).isEmpty, "seed \(seed)")
  }

  @Test(arguments: Seeds.property)
  func `validation is deterministic`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    document["zzz_unknown"] = .table([:])
    #expect(schema.refusals(in: document) == schema.refusals(in: document))
  }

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

  @Test(arguments: Seeds.property)
  func `an unknown table is exactly one refusal`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    var document = generator.conformingDocument(for: schema)
    document["zzz"] = .table([:])
    #expect(schema.refusals(in: document) == [.unknownTable("zzz")], "seed \(seed)")
  }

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

  // MARK: Picking something to break

  /// A key chosen to break: its full path, the table it sits in, and itself.
}

// MARK: - Helpers

private extension SchemaValidationPropertyTests {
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
    in schema: GeneratedSchema, document: [String: ConfigValue], seed: UInt64,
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

extension [String: ConfigValue] {
  /// Sets a (possibly dotted) key inside the table at `tablePath`.
  mutating func setting(_ segments: [String], to value: ConfigValue, in tablePath: String) {
    let route = tablePath.split(separator: ".").map(String.init) + segments
    self = Self.updated(self, route: route[...], to: value)
  }

  /// Removes a (possibly dotted) key from the table at `tablePath`.
  mutating func removingKey(_ key: any KeyDescribing, from tablePath: String) {
    let route = tablePath.split(separator: ".").map(String.init)
      + key.name.split(separator: ".").map(String.init)
    self = Self.updated(self, route: route[...], to: nil)
  }

  private static func updated(
    _ table: [String: ConfigValue], route: ArraySlice<String>, to value: ConfigValue?,
  ) -> [String: ConfigValue] {
    var copy = table
    guard let head = route.first else { return copy }
    if route.count == 1 {
      copy[head] = value
      return copy
    }
    let nested = copy[head]?.table ?? [:]
    copy[head] = .table(updated(nested, route: route.dropFirst(), to: value))
    return copy
  }
}
