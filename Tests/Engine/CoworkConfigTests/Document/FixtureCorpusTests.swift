import Testing
@testable import CoworkConfig

/// Every file in the corpus does what its folder says. Adding a case is adding a
/// file; nothing here changes.
struct FixtureCorpusTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  @Test func `the corpus is not empty in any group`() {
    #expect(Fixtures.valid.count >= 3)
    #expect(Fixtures.malformed.count >= 5)
    #expect(Fixtures.invalid.count >= 8)
  }

  @Test(arguments: Fixtures.valid)
  func `a valid file reads and earns no refusal`(file: Fixtures.File) throws {
    let document = try reader.read(file.text)
    #expect(KnownSchemas.shipped.refusals(in: document).isEmpty)
  }

  @Test(arguments: Fixtures.malformed)
  func `a malformed file is refused by the reader`(file: Fixtures.File) throws {
    let text = try file.text
    #expect(throws: Malformed.self) { try reader.read(text) }
  }

  @Test(arguments: Fixtures.invalid)
  func `an invalid file earns exactly the refusals listed beside it`(file: Fixtures.File) throws {
    let document = try reader.read(file.text)
    let refusals = KnownSchemas.shipped.refusals(in: document)
    #expect(try Set(refusals.map(\.path)) == (Fixtures.expectedPaths(for: file)), "\(refusals)")
    for refusal in refusals {
      #expect(!refusal.message.isEmpty)
    }
  }

  @Test(arguments: Fixtures.invalid)
  func `every invalid fixture has its expectations beside it`(file: Fixtures.File) throws {
    _ = try Fixtures.expectedPaths(for: file)
  }
}
