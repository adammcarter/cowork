import Testing
import TestSupport
@testable import CoworkConfig

/// Every file in the corpus does what its folder says. Adding a case is adding a
/// file; nothing here changes.
@Suite("config.document.the-corpus-does-what-its-folders-say")
struct TheCorpusDoesWhatItsFoldersSayTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.the-corpus-is-not-empty-in-any-group
  @Test func `the corpus is not empty in any group`() {
    #expect(Fixtures.valid.count >= 3)
    #expect(Fixtures.malformed.count >= 5)
    #expect(Fixtures.invalid.count >= 8)
    #expect(Fixtures.semantic.count >= 5)
  }

  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.the-corpus-is-not-empty-in-any-group

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.a-valid-file-reads-and-earns-no-refusal
  @Test(arguments: Fixtures.valid)
  func `a valid file reads and earns no refusal`(file: Fixtures.File) throws {
    let document = try reader.read(file.text)
    #expect(KnownSchemas.shipped.refusals(in: document).isEmpty)
  }

  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.a-valid-file-reads-and-earns-no-refusal

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.a-malformed-file-is-refused-by-the-reader
  @Test(arguments: Fixtures.malformed)
  func `a malformed file is refused by the reader`(file: Fixtures.File) throws {
    let text = try file.text
    #expect(throws: Malformed.self) { try reader.read(text) }
  }

  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.a-malformed-file-is-refused-by-the-reader

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.an-invalid-file-earns-exactly-the-refusals-listed-beside-it
  @Test(arguments: Fixtures.invalid)
  func `an invalid file earns exactly the refusals listed beside it`(file: Fixtures.File) throws {
    let document = try reader.read(file.text)
    let refusals = KnownSchemas.shipped.refusals(in: document)
    #expect(try Set(refusals.map(\.path)) == (Fixtures.expectedPaths(for: file)), "\(refusals)")
    for refusal in refusals {
      #expect(!refusal.message.isEmpty)
    }
  }

  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.an-invalid-file-earns-exactly-the-refusals-listed-beside-it

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.every-refused-fixture-has-its-expectations-beside-it
  @Test(arguments: Fixtures.invalid + Fixtures.semantic)
  func `every refused fixture has its expectations beside it`(file: Fixtures.File) throws {
    _ = try Fixtures.expectedPaths(for: file)
  }

  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.every-refused-fixture-has-its-expectations-beside-it

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.a-valid-file-loads-into-a-configuration
  @Test(arguments: Fixtures.valid)
  func `a valid file loads into a configuration`(file: Fixtures.File) throws {
    let outcome = try V1Loader().load(reader.read(file.text))
    #expect(outcome.configuration != nil, "\(outcome.refusals)")
  }

  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.a-valid-file-loads-into-a-configuration

  // @use-case:config.document.the-corpus-does-what-its-folders-say#unit-tests.a-semantic-fixture-passes-the-shape-check-and-is-refused-by-the-loader-as-listed
  @Test(arguments: Fixtures.semantic)
  func `a semantic fixture passes the shape check and is refused by the loader as listed`(
    file: Fixtures.File,
  ) throws {
    let document = try reader.read(file.text)
    #expect(KnownSchemas.shipped.refusals(in: document).isEmpty)
    let refusals = V1Loader().load(document).refusals
    #expect(try Set(refusals.map(\.path)) == (Fixtures.expectedPaths(for: file)), "\(refusals)")
  }
  // @use-case:end config.document.the-corpus-does-what-its-folders-say#unit-tests.a-semantic-fixture-passes-the-shape-check-and-is-refused-by-the-loader-as-listed
}
