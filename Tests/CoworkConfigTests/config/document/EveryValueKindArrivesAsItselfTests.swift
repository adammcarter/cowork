import Testing
@testable import CoworkConfig

/// The one adapter over the TOML library. Everything else in the package sees a
/// `ConfigValue` tree and never the library, so this is the only place the
/// library's behaviour is pinned.
@Suite("config.document.every-value-kind-arrives-as-itself")
struct EveryValueKindArrivesAsItselfTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.document.every-value-kind-arrives-as-itself#unit-tests.every-value-kind-arrives-as-itself
  @Test func `every value kind arrives as itself`() throws {
    let document = try reader.read(
      """
      schema = 1
      name = "text"
      flag = true
      list = ["a", "b"]
      [table]
      inner = 2
      """,
    )
    #expect(document["schema"] == .integer(1))
    #expect(document["name"] == .string("text"))
    #expect(document["flag"] == .boolean(true))
    #expect(document["list"] == .array([.string("a"), .string("b")]))
    #expect(document["table"] == .table(["inner": .integer(2)]))
  }

  // @use-case:end config.document.every-value-kind-arrives-as-itself#unit-tests.every-value-kind-arrives-as-itself

  // @use-case:config.document.every-value-kind-arrives-as-itself#unit-tests.a-dotted-key-is-a-nested-table-which-is-what-toml-means-by-it
  @Test func `a dotted key is a nested table, which is what TOML means by it`() throws {
    let document = try reader.read("workers.attachment = \"detached\"")
    #expect(document["workers"] == .table(["attachment": .string("detached")]))
  }

  // @use-case:end config.document.every-value-kind-arrives-as-itself#unit-tests.a-dotted-key-is-a-nested-table-which-is-what-toml-means-by-it

  // @use-case:config.document.every-value-kind-arrives-as-itself#unit-tests.a-keyed-table-family-is-a-table-of-tables
  @Test func `a keyed table family is a table of tables`() throws {
    let document = try reader.read(
      """
      [cli.claude]
      executable = "a"
      [cli.codex]
      executable = "b"
      """,
    )
    #expect(
      document["cli"] == .table([
        "claude": .table(["executable": .string("a")]),
        "codex": .table(["executable": .string("b")]),
      ]),
    )
  }

  // @use-case:end config.document.every-value-kind-arrives-as-itself#unit-tests.a-keyed-table-family-is-a-table-of-tables

  // @use-case:config.document.every-value-kind-arrives-as-itself#unit-tests.an-empty-file-is-an-empty-document
  @Test func `an empty file is an empty document`() throws {
    #expect(try reader.read("").isEmpty)
    #expect(try reader.read("# only a comment\n").isEmpty)
  }
  // @use-case:end config.document.every-value-kind-arrives-as-itself#unit-tests.an-empty-file-is-an-empty-document
}
