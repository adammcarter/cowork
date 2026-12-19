import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.status.each-surface-says-which-answer-it-serves")
struct EachSurfaceSaysWhichAnswerItServesTests {
  // @use-case:tools.status.each-surface-says-which-answer-it-serves#unit-tests.no-extractor-means-both-surfaces-serve-the-transcript
  @Test func `no extractor means both surfaces serve the transcript`() async throws {
    let surfaces = try await read(outputRule: "raw")
    #expect(surfaces.status["served"] == "transcript")
    #expect(surfaces.status["extractor"] == JSON.null)
    #expect(surfaces.output["served"] == "transcript")
    #expect(surfaces.status["served"] == surfaces.output["served"])
  }

  // @use-case:end tools.status.each-surface-says-which-answer-it-serves#unit-tests.no-extractor-means-both-surfaces-serve-the-transcript

  // @use-case:tools.status.each-surface-says-which-answer-it-serves#unit-tests.an-extractor-is-named-by-status-without-either-surface-changing-what-it-serves
  /// An extractor says how the answer was chosen, not that the bytes were
  /// swapped for it. Both surfaces serve the transcript either way, so the two
  /// words agree — they used to differ, which read as though one surface were
  /// showing something the other was hiding.
  @Test func `an extractor is named by status without either surface changing what it serves`()
    async throws
  {
    let surfaces = try await read(outputRule: "stream_json_result")
    #expect(surfaces.status["extractor"] == "stream_json_result")
    #expect(surfaces.status["served"] == "transcript")
    #expect(surfaces.output["served"] == "transcript")
    #expect(surfaces.status["served"] == surfaces.output["served"])
  }

  // @use-case:end tools.status.each-surface-says-which-answer-it-serves#unit-tests.an-extractor-is-named-by-status-without-either-surface-changing-what-it-serves

  // @use-case:tools.status.each-surface-says-which-answer-it-serves#unit-tests.a-record-with-no-extractor-evidence-never-claims-an-extraction
  @Test func `a record with no extractor evidence never claims an extraction`() async throws {
    let surfaces = try await read(outputRule: nil)
    #expect(surfaces.status["served"] == "transcript")
    #expect(surfaces.status["extractor"] == JSON.null)
  }
  // @use-case:end tools.status.each-surface-says-which-answer-it-serves#unit-tests.a-record-with-no-extractor-evidence-never-claims-an-extraction
}

private extension EachSurfaceSaysWhichAnswerItServesTests {
  struct Surfaces {
    let status: JSON
    let output: JSON
  }

  func read(outputRule: String?) async throws -> Surfaces {
    let rig = try await WriteToolsRig.open()
    var record = ToolsRig.record
    record.outputRule = outputRule
    try await rig.stage.records.create(record)
    try await rig.stage.output.append(Data("READY".utf8), to: .stdout, of: record.id)
    try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
    try await rig.stage.output.seal(record.id)
    let status = try #require(readTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_status" })
    let output = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_output" })
    let answers = await Surfaces(
      status: status.call(arguments: ["id": .string(ToolsRig.id)]).value["structuredContent"],
      output: output.call(arguments: [
        "id": .string(ToolsRig.id),
        "source": "stdout",
      ]).value["structuredContent"],
    )
    await rig.close()
    return answers
  }
}
