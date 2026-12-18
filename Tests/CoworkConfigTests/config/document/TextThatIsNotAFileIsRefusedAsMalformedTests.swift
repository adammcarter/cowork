import Testing
@testable import CoworkConfig

/// The one adapter over the TOML library. Everything else in the package sees a
/// `ConfigValue` tree and never the library, so this is the only place the
/// library's behaviour is pinned.
@Suite("config.document.text-that-is-not-a-file-is-refused-as-malformed")
struct TextThatIsNotAFileIsRefusedAsMalformedTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.document.text-that-is-not-a-file-is-refused-as-malformed#unit-tests.text-that-is-not-toml-is-refused-as-malformed-never-read-as-empty
  @Test(arguments: ["schema = ", "[unclosed", "a = 1\na = 2", "= 3", "x = 'unterminated"])
  func `text that is not TOML is refused as malformed, never read as empty`(text: String) {
    #expect(throws: Malformed.self) { try reader.read(text) }
  }

  // @use-case:end config.document.text-that-is-not-a-file-is-refused-as-malformed#unit-tests.text-that-is-not-toml-is-refused-as-malformed-never-read-as-empty

  // @use-case:config.document.text-that-is-not-a-file-is-refused-as-malformed#unit-tests.a-float-is-refused-because-no-key-takes-one
  @Test func `a float is refused, because no key takes one`() {
    #expect(throws: Malformed.self) { try reader.read("x = 1.5") }
  }
  // @use-case:end config.document.text-that-is-not-a-file-is-refused-as-malformed#unit-tests.a-float-is-refused-because-no-key-takes-one
}
