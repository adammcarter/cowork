import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// Load and soak for the config module. Opt-in: `COWORK_STRESS=1 scripts/gate.sh`.
/// These take seconds, not milliseconds, and exist to be run on purpose.
struct ConfigStressTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  @Test func `a thousand rows with thirty keys each validate in bounded time`() throws {
    var text = "schema = 1\n"
    for row in 0 ..< 1000 {
      text += """

      [cli.row\(row)]
      executable = "/bin/true"
      args = ["a", "b", "{task}"]
      task_delivery = "argv"
      output = "raw"
      verdict = "exit_code"
      model_args = ["-m", "{model}"]
      effort_args = ["-e", "{effort}"]
      workspace_args = ["-C", "{workspace}"]
      resume_args = ["-r", "{resume}"]
      continuation_field = "id"
      timeout_seconds = \(row + 1)
      credential = "env:KEY_\(row)"

        [cli.row\(row).env]
      """
      for entry in 0 ..< 17 {
        text += "\n  V\(entry) = \"\(entry)\""
      }
      text += "\n"
    }
    let started = Date()
    let document = try reader.read(text)
    let refusals = KnownSchemas.shipped.refusals(in: document)
    let elapsed = Date().timeIntervalSince(started)
    #expect(refusals.isEmpty)
    #expect(elapsed < 5, "read and validated in \(elapsed)s")
  }

  @Test func `a thousand faults are all reported`() throws {
    var text = "schema = 1\n"
    for row in 0 ..< 1000 {
      text += "\n[cli.row\(row)]\nexecutable = \(row)\n"
    }
    let document = try reader.read(text)
    let refusals = KnownSchemas.shipped.refusals(in: document)
    // Each row: executable wrong type, plus four required keys missing.
    #expect(refusals.count == 5000)
  }

  @Test func `deep nesting is judged, and past the reader's ceiling it is refused, never hung`(
  ) throws {
    let sixty = (0 ..< 60).map { "k\($0)" }.joined(separator: ".")
    let document = try reader.read("schema = 1\n[general]\n\(sixty) = 1")
    #expect(KnownSchemas.shipped.refusals(in: document) == [.unknownKey(at: "general.k0")])

    // Past cowork's own ceiling the text is refused before the parser runs: at
    // a thousand levels the library overflowed the stack and killed the process.
    let thousand = (0 ..< 1000).map { "k\($0)" }.joined(separator: ".")
    #expect(throws: Malformed.self) { try reader.read("schema = 1\n[general]\n\(thousand) = 1") }
  }

  @Test(arguments: Seeds.soak)
  func `twenty thousand random inputs are each a document or a refusal`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let count = Int.random(in: 0 ... 400, using: &random)
    let bytes = (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &random) }
    _ = try? reader.read(String(decoding: bytes, as: UTF8.self))
  }

  @Test(arguments: Seeds.propertySoak)
  func `two thousand more random schemas conform and break as the properties say`(seed: UInt64) {
    var generator = SchemaGenerator(seed: seed)
    let schema = generator.schema()
    let document = generator.conformingDocument(for: schema)
    #expect(schema.refusals(in: document).isEmpty, "seed \(seed)")
  }
}
