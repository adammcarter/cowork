//: @use-case:config.schema.a_key_is_found_by_its_dotted_path_on_any_schema
import Testing
@testable import CoworkConfig

/// What every schema can do, proven on a schema written for the purpose rather
/// than on version 1. If these pass, `SchemaV1` gets the behaviour for free and
/// so does the next version.
@Suite("config.schema.a_key_is_found_by_its_dotted_path_on_any_schema")
struct AKeyIsFoundByItsDottedPathOnAnySchemaTests {
  /// Five lines of schema: one top-level key, a plain table with a dotted key, a
  /// keyed table with a subtable.
  let schema: any SchemaDescribing = FakeSchema()

  @Test func `a table is found by name, and a missing one is nil`() {
    #expect(schema.table("plain")?.kind == .single)
    #expect(schema.table("family")?.kind == .keyed)
    #expect(schema.table("absent") == nil)
  }

  @Test func `a key is found by its dotted path, through subtables`() {
    #expect(schema.key(at: "family.top")?.type == .string)
    #expect(schema.key(at: "family.inner.deep")?.type == .integer)
  }

  @Test func `a key whose own name holds a dot is still found`() {
    #expect(schema.key(at: "plain.dotted.name")?.type == .boolean)
  }

  @Test(arguments: [
    "",
    "plain",
    "plain.absent",
    "family.inner",
    "family.inner.absent",
    "nowhere.x"
  ])
  func `a path that names no key is nil`(path: String) {
    #expect(schema.key(at: path) == nil)
  }

  @Test func `every table is listed with its path, depth first`() {
    #expect(schema.allTables.map(\.path) == ["plain", "family", "family.inner"])
  }

  @Test func `every key is listed with its path, top level first`() {
    #expect(
      schema.allKeys.map(\.path) == [
        "schema",
        "plain.dotted.name",
        "family.top",
        "family.inner.deep",
      ],
    )
  }

  @Test func `a default is read only from an optional key`() {
    let optional = Key("a", .string, .optional(default: "x"), meaning: "m")
    let required = Key("b", .string, .required, meaning: "m")
    let feature = Key("c", .string, meaning: "m")
    #expect(optional.defaultValue == "x")
    #expect(required.defaultValue == nil)
    #expect(feature.defaultValue == nil)
  }
}

// MARK: - Helpers

private extension AKeyIsFoundByItsDottedPathOnAnySchemaTests {
  struct FakeSchema: SchemaDescribing {
    let version = 7
    let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
    let tables: [any TableDescribing] = [
      Table("plain", keys: [Key("dotted.name", .boolean, meaning: "a key with a dot in it")]),
      Table(
        "family",
        kind: .keyed,
        keys: [Key("top", .string, .required, meaning: "on the row")],
        subtables: [Table("inner", keys: [Key("deep", .integer, meaning: "beneath the row")])],
      ),
    ]
  }
}

//: @use-case:end config.schema.a_key_is_found_by_its_dotted_path_on_any_schema
