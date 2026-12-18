import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// An id is a closed grammar, because it becomes a directory name, a monitor
/// token and a word in a shell command cowork mints.
@Suite("records.model.anything-outside-the-grammar-is-not-an-id")
struct AnythingOutsideTheGrammarIsNotAnIdTests {
  // @use-case:records.model.anything-outside-the-grammar-is-not-an-id#unit-tests.anything-outside-the-grammar-is-not-an-id
  @Test(arguments: Hostile.strings + [
    "d_", "d_abc", "D_0123456789ABCDEFGHJKMNPQRS", "d_0123456789abcdefghjkmnpqrs",
    "d_0123456789ABCDEFGHJKMNPQR", "d_0123456789ABCDEFGHJKMNPQRST", "d_0123456789ABCDEFGHIJKLMNOP",
    "x_0123456789ABCDEFGHJKMNPQRS", " d_0123456789ABCDEFGHJKMNPQRS",
    "d_0123456789ABCDEFGHJKMNPQRS/",
  ])
  func `anything outside the grammar is not an id`(text: String) {
    #expect(DispatchID(text) == nil, "\(text.debugDescription)")
  }

  // @use-case:end records.model.anything-outside-the-grammar-is-not-an-id#unit-tests.anything-outside-the-grammar-is-not-an-id

  // @use-case:records.model.anything-outside-the-grammar-is-not-an-id#unit-tests.the-one-valid-spelling-is-an-id
  @Test func `the one valid spelling is an id`() {
    #expect(DispatchID("d_0123456789ABCDEFGHJKMNPQRS") != nil)
  }

  // @use-case:end records.model.anything-outside-the-grammar-is-not-an-id#unit-tests.the-one-valid-spelling-is-an-id

  // @use-case:records.model.anything-outside-the-grammar-is-not-an-id#unit-tests.an-id-round-trips-through-json-and-a-bad-one-is-refused-on-the-way-in
  @Test func `an id round-trips through JSON, and a bad one is refused on the way in`() throws {
    let id = try #require(DispatchID("d_0123456789ABCDEFGHJKMNPQRS"))
    let data = try JSONEncoder().encode([id])
    #expect(String(decoding: data, as: UTF8.self) == "[\"d_0123456789ABCDEFGHJKMNPQRS\"]")
    #expect(try JSONDecoder().decode([DispatchID].self, from: data) == [id])
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode([DispatchID].self, from: Data("[\"d_nope\"]".utf8))
    }
  }
  // @use-case:end records.model.anything-outside-the-grammar-is-not-an-id#unit-tests.an-id-round-trips-through-json-and-a-bad-one-is-refused-on-the-way-in
}
