import Testing
import TestSupport
@testable import CoworkConfig

/// The first line of a file names its schema, and the file is validated against
/// that declaration and no other.
@Suite("config.validation.a-version-nobody-knows-is-refused-by-number")
struct AVersionNobodyKnowsIsRefusedByNumberTests {
  let known = KnownSchemas([Old(), New()])

  // @use-case:config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.a-version-is-found-by-number-and-an-unknown-one-is-not
  @Test func `a version is found by number, and an unknown one is not`() {
    #expect(known.schema(for: 1)?.version == 1)
    #expect(known.schema(for: 2)?.version == 2)
    #expect(known.schema(for: 3) == nil)
  }

  // @use-case:end config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.a-version-is-found-by-number-and-an-unknown-one-is-not

  // @use-case:config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.a-document-is-validated-against-the-schema-its-first-line-names
  @Test func `a document is validated against the schema its first line names`() {
    #expect(known.refusals(in: ["schema": .integer(1), "a": .table(["x": .string("v")])]).isEmpty)
    #expect(known.refusals(in: ["schema": .integer(2), "b": .table(["y": .string("v")])]).isEmpty)
    #expect(known.refusals(in: ["schema": .integer(1), "b": .table([:])]) == [.unknownTable("b")])
  }

  // @use-case:end config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.a-document-is-validated-against-the-schema-its-first-line-names

  // @use-case:config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.a-version-nobody-knows-is-refused-by-number-and-nothing-else-is-said
  @Test func `a version nobody knows is refused by number, and nothing else is said`() {
    #expect(known
      .refusals(in: ["schema": .integer(3), "zzz": .table([:])]) == [.unsupportedSchemaVersion(3)])
  }

  // @use-case:end config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.a-version-nobody-knows-is-refused-by-number-and-nothing-else-is-said

  // @use-case:config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.the-schemas-cowork-ships-are-version-one-alone-for-now
  @Test func `the schemas cowork ships are version one alone, for now`() {
    #expect(KnownSchemas.shipped.versions == [1])
  }

  // @use-case:end config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.the-schemas-cowork-ships-are-version-one-alone-for-now

  // @use-case:config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.the-loader-refuses-a-version-nobody-knows-by-number-alone
  @Test(arguments: [0, 2, 9, Int.max])
  func `the loader refuses a version nobody knows, by number alone`(version: Int) {
    let outcome = V1Loader().load(["schema": .integer(version), "zzz": .table([:])])
    #expect(outcome.configuration == nil)
    #expect(outcome.refusals == [.unsupportedSchemaVersion(version)])
  }
  // @use-case:end config.validation.a-version-nobody-knows-is-refused-by-number#unit-tests.the-loader-refuses-a-version-nobody-knows-by-number-alone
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
