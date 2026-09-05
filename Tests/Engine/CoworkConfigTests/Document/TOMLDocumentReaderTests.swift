import Testing
@testable import CoworkConfig

/// The one adapter over the TOML library. Everything else in the package sees a
/// `ConfigValue` tree and never the library, so this is the only place the
/// library's behaviour is pinned.
struct TOMLDocumentReaderTests {
  let reader: any DocumentReading = TOMLDocumentReader()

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

  @Test func `a dotted key is a nested table, which is what TOML means by it`() throws {
    let document = try reader.read("workers.attachment = \"detached\"")
    #expect(document["workers"] == .table(["attachment": .string("detached")]))
  }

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

  @Test func `an empty file is an empty document`() throws {
    #expect(try reader.read("").isEmpty)
    #expect(try reader.read("# only a comment\n").isEmpty)
  }

  @Test(arguments: ["schema = ", "[unclosed", "a = 1\na = 2", "= 3", "x = 'unterminated"])
  func `text that is not TOML is refused as malformed, never read as empty`(text: String) {
    #expect(throws: Malformed.self) { try reader.read(text) }
  }

  @Test func `a float is refused, because no key takes one`() {
    #expect(throws: Malformed.self) { try reader.read("x = 1.5") }
  }
}
