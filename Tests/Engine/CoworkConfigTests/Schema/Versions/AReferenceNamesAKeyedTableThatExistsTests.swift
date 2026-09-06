//: @use-case:config.schema.a_reference_names_a_keyed_table_that_exists
import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.a_reference_names_a_keyed_table_that_exists")
struct AReferenceNamesAKeyedTableThatExistsTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  @Test func `a reference to another table names a keyed table that exists`() {
    for key in schema.allKeys {
      guard case let .identifiers(in: table) = key.value.type else { continue }
      #expect(schema.table(table)?.kind == .keyed, "\(key.path) refers to [\(table)]")
    }
  }
}

//: @use-case:end config.schema.a_reference_names_a_keyed_table_that_exists
