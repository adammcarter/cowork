//: @use-case:config.validation.a_version_nobody_knows_is_refused_by_number
import Testing
@testable import CoworkConfig

/// The first line of a file names its schema, and the file is validated against
/// that declaration and no other.
@Suite("config.validation.a_version_nobody_knows_is_refused_by_number")
struct AVersionNobodyKnowsIsRefusedByNumberTests {
  let known = KnownSchemas([Old(), New()])

  @Test func `a version is found by number, and an unknown one is not`() {
    #expect(known.schema(for: 1)?.version == 1)
    #expect(known.schema(for: 2)?.version == 2)
    #expect(known.schema(for: 3) == nil)
  }

  @Test func `a document is validated against the schema its first line names`() {
    #expect(known.refusals(in: ["schema": .integer(1), "a": .table(["x": .string("v")])]).isEmpty)
    #expect(known.refusals(in: ["schema": .integer(2), "b": .table(["y": .string("v")])]).isEmpty)
    #expect(known.refusals(in: ["schema": .integer(1), "b": .table([:])]) == [.unknownTable("b")])
  }

  @Test func `a version nobody knows is refused by number, and nothing else is said`() {
    #expect(known
      .refusals(in: ["schema": .integer(3), "zzz": .table([:])]) == [.unsupportedSchemaVersion(3)])
  }

  @Test func `the schemas cowork ships are version one alone, for now`() {
    #expect(KnownSchemas.shipped.versions == [1])
  }
}

// MARK: - Helpers

private extension AVersionNobodyKnowsIsRefusedByNumberTests {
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

//: @use-case:end config.validation.a_version_nobody_knows_is_refused_by_number
