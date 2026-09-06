//: @use-case:records.model.a_minted_id_is_unique_time_ordered_and_parses_back
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// An id is a closed grammar, because it becomes a directory name, a monitor
/// token and a word in a shell command cowork mints.
@Suite("records.model.a_minted_id_is_unique_time_ordered_and_parses_back")
struct AMintedIdIsUniqueTimeOrderedAndParsesBackTests {
  @Test func `a minted id parses back to itself`() {
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1_725_000_000_000)
    #expect(id.value.hasPrefix("d_"))
    #expect(id.value.count == 28)
    #expect(DispatchID(id.value) == id)
  }

  @Test(arguments: Seeds.property)
  func `minted ids are unique and use only the alphabet`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let first = DispatchID(minting: &random, at: 1)
    let second = DispatchID(minting: &random, at: 1)
    #expect(first != second)
    #expect(first.value.dropFirst(2).allSatisfy(DispatchID.alphabet.contains))
  }

  @Test func `ids minted later sort later`() {
    var random = SeededGenerator(seed: 3)
    let earlier = DispatchID(minting: &random, at: 1000)
    let later = DispatchID(minting: &random, at: 1001)
    #expect(earlier.value < later.value)
  }
}

//: @use-case:end records.model.a_minted_id_is_unique_time_ordered_and_parses_back
