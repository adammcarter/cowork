import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// An id is a closed grammar, because it becomes a directory name, a monitor
/// token and a word in a shell command cowork mints.
@Suite("records.model.a-minted-id-is-unique-time-ordered-and-parses-back")
struct AMintedIdIsUniqueTimeOrderedAndParsesBackTests {
  // @use-case:records.model.a-minted-id-is-unique-time-ordered-and-parses-back#unit-tests.a-minted-id-parses-back-to-itself
  @Test func `a minted id parses back to itself`() {
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1_725_000_000_000)
    #expect(id.value.hasPrefix("d_"))
    #expect(id.value.count == 28)
    #expect(DispatchID(id.value) == id)
  }

  // @use-case:end records.model.a-minted-id-is-unique-time-ordered-and-parses-back#unit-tests.a-minted-id-parses-back-to-itself

  // @use-case:records.model.a-minted-id-is-unique-time-ordered-and-parses-back#unit-tests.minted-ids-are-unique-and-use-only-the-alphabet
  @Test(arguments: Seeds.property)
  func `minted ids are unique and use only the alphabet`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let first = DispatchID(minting: &random, at: 1)
    let second = DispatchID(minting: &random, at: 1)
    #expect(first != second)
    #expect(first.value.dropFirst(2).allSatisfy(DispatchID.alphabet.contains))
  }

  // @use-case:end records.model.a-minted-id-is-unique-time-ordered-and-parses-back#unit-tests.minted-ids-are-unique-and-use-only-the-alphabet

  // @use-case:records.model.a-minted-id-is-unique-time-ordered-and-parses-back#unit-tests.ids-minted-later-sort-later
  @Test func `ids minted later sort later`() {
    var random = SeededGenerator(seed: 3)
    let earlier = DispatchID(minting: &random, at: 1000)
    let later = DispatchID(minting: &random, at: 1001)
    #expect(earlier.value < later.value)
  }
  // @use-case:end records.model.a-minted-id-is-unique-time-ordered-and-parses-back#unit-tests.ids-minted-later-sort-later
}
