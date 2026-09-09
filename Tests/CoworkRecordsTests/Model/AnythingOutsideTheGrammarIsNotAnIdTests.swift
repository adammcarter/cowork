//: @use-case:records.model.anything_outside_the_grammar_is_not_an_id
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// An id is a closed grammar, because it becomes a directory name, a monitor
/// token and a word in a shell command cowork mints.
@Suite("records.model.anything_outside_the_grammar_is_not_an_id")
struct AnythingOutsideTheGrammarIsNotAnIdTests {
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

//: @use-case:end records.model.anything_outside_the_grammar_is_not_an_id
