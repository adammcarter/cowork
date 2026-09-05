import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// An id is a closed grammar, because it becomes a directory name, a monitor
/// token and a word in a shell command cowork mints.
struct DispatchIDTests {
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

  @Test(arguments: Hostile.strings + [
    "d_", "d_abc", "D_0123456789ABCDEFGHJKMNPQRS", "d_0123456789abcdefghjkmnpqrs",
    "d_0123456789ABCDEFGHJKMNPQR", "d_0123456789ABCDEFGHJKMNPQRST", "d_0123456789ABCDEFGHIJKLMNOP",
    "x_0123456789ABCDEFGHJKMNPQRS", " d_0123456789ABCDEFGHJKMNPQRS",
    "d_0123456789ABCDEFGHJKMNPQRS/",
  ])
  func `anything outside the grammar is not an id`(text: String) {
    #expect(DispatchID(text) == nil, "\(text.debugDescription)")
  }

  @Test func `the one valid spelling is an id`() {
    #expect(DispatchID("d_0123456789ABCDEFGHJKMNPQRS") != nil)
  }

  @Test func `an id round-trips through JSON, and a bad one is refused on the way in`() throws {
    let id = try #require(DispatchID("d_0123456789ABCDEFGHJKMNPQRS"))
    let data = try JSONEncoder().encode([id])
    #expect(String(decoding: data, as: UTF8.self) == "[\"d_0123456789ABCDEFGHJKMNPQRS\"]")
    #expect(try JSONDecoder().decode([DispatchID].self, from: data) == [id])
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode([DispatchID].self, from: Data("[\"d_nope\"]".utf8))
    }
  }
}
