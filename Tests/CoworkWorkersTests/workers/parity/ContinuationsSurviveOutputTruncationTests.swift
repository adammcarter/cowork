import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.parity.continuations-survive-output-truncation")
struct ContinuationsSurviveOutputTruncationTests {
  // @use-case:workers.parity.continuations-survive-output-truncation#unit-tests.private-continuation-survives-retention-and-later-noise
  @Test(arguments: [0, 1, 16])
  func `private continuation survives retention and later noise`(ceiling: Int) async throws {
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, Data(#"{"session_id":"resume-"#.utf8)),
        .output(.stdout, Data("handle\"}\n".utf8)),
        .output(.stderr, Data("{\"session_id\":\"wrong\"}\n".utf8)),
        .output(.stdout, Data(
          repeating: 120,
          count: 100_000,
        )),
        .exited(0),
      ],
      ceiling: ceiling,
    )
    _ = try await stage.run()
    #expect(await stage.records.read(stage.id)?.continuation == "resume-handle")
  }

  // @use-case:end workers.parity.continuations-survive-output-truncation#unit-tests.private-continuation-survives-retention-and-later-noise

  // @use-case:workers.parity.continuations-survive-output-truncation#unit-tests.oversized-line-cannot-impersonate-a-frame-at-its-tail
  @Test func `oversized line cannot impersonate a frame at its tail`() async throws {
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, Data(
          repeating: 120,
          count: 2_000_000,
        )),
        .output(.stdout, Data("{\"session_id\":\"fake\"}\n".utf8)),
        .output(.stdout, Data(#"{"session_id":"real"}"#.utf8)),
        .exited(0),
      ],
    )
    _ = try await stage.run()
    #expect(await stage.records.read(stage.id)?.continuation == "real")
  }

  // @use-case:end workers.parity.continuations-survive-output-truncation#unit-tests.oversized-line-cannot-impersonate-a-frame-at-its-tail

  // @use-case:workers.parity.continuations-survive-output-truncation#unit-tests.empty-and-oversized-handles-are-not-evidence
  @Test(arguments: ["", String(
    repeating: "x",
    count: 4097,
  )])
  func `empty and oversized handles are not evidence`(value: String) async throws {
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    let bytes = try JSONSerialization.data(withJSONObject: ["session_id": value])
    let stage = try ParityStage(
      row: row,
      events: [.output(.stdout, bytes), .exited(0)],
    )
    _ = try await stage.run()
    #expect(await stage.records.read(stage.id)?.continuation == nil)
  }

  // @use-case:end workers.parity.continuations-survive-output-truncation#unit-tests.empty-and-oversized-handles-are-not-evidence

  // @use-case:workers.parity.continuations-survive-output-truncation#unit-tests.oversize-stream-stays-bounded-and-later-frames-still-count
  @Test(.soak) func `oversize stream stays bounded and later frames still count`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.continuationField = "session_id"
    var events = [ProcessEvent](
      repeating: .output(.stdout, Data(
        repeating: 120,
        count: 65536,
      )),
      count: 256,
    )
    events.append(.output(.stdout, Data("\n{\"session_id\":\"after-load\"}\n".utf8)))
    events.append(.exited(0))
    let stage = try ParityStage(
      row: row,
      events: events,
      ceiling: 0,
    )
    _ = try await stage.run()
    #expect(await stage.records.read(stage.id)?.continuation == "after-load")
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes.isEmpty)
  }
  // @use-case:end workers.parity.continuations-survive-output-truncation#unit-tests.oversize-stream-stays-bounded-and-later-frames-still-count
}
