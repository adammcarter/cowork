import CoworkFailures
import Foundation
import Testing

@Suite("registry.cross-process.a-failure-crosses-as-a-word-and-an-id")
struct AFailureCrossesAsAWordAndAnIdTests {
  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.a-said-failure-carries-no-text
  @Test
  func `a said failure encodes its kind, word and id and nothing else`() throws {
    let said = SaidFailure(word: .fault("unreadable"), id: "d_01HZX3Q5RK0000000000000000")

    let object = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(said)) as? [String: String],
    )

    #expect(object == ["kind": "fault", "word": "unreadable", "id": "d_01HZX3Q5RK0000000000000000"])
    #expect(try JSONDecoder().decode(SaidFailure.self, from: JSONEncoder().encode(said)) == said)
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.a-said-failure-carries-no-text

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.a-said-failure-with-no-id-leaves-the-key-out
  @Test
  func `a said failure with no id leaves the key out`() throws {
    let said = SaidFailure(word: .refused("cancel.not_owned"), id: nil)

    let object = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(said)) as? [String: String],
    )

    #expect(object == ["kind": "refused", "word": "cancel.not_owned"])
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.a-said-failure-with-no-id-leaves-the-key-out

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.edge-a-word-that-is-not-a-word-decodes-unworded
  @Test(arguments: [
    "/Users/someone/.cowork/records/d_x/record.json",
    "CoworkRecords.RecordStoreFailure.unreadable(nil, \"x\")",
    "Unreadable",
    "",
    "has space",
    "line\nbreak",
    "escape\u{1B}[31m",
    String(repeating: "a", count: 65),
  ])
  func `a word that is not in the grammar decodes as failure.unworded`(text: String) throws {
    let line = try JSONSerialization.data(withJSONObject: ["kind": "refused", "word": text])

    let said = try JSONDecoder().decode(SaidFailure.self, from: line)

    #expect(said.word.text == "failure.unworded")
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.edge-a-word-that-is-not-a-word-decodes-unworded

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.edge-an-id-that-is-not-an-id-is-dropped
  @Test(arguments: [
    "/Users/someone/.cowork",
    "d_01 with space",
    "",
    "line\nbreak",
    String(repeating: "a", count: 129),
  ])
  func `an id that is not an id is dropped`(text: String) throws {
    let line = try JSONSerialization.data(
      withJSONObject: ["kind": "fault", "word": "unreadable", "id": text],
    )

    let said = try JSONDecoder().decode(SaidFailure.self, from: line)

    #expect(said.id == nil)
    #expect(said.word == .fault("unreadable"))
  }
  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.edge-an-id-that-is-not-an-id-is-dropped
}
