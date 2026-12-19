import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite(
  "conversations.stdin.live-input-transfers-frames-and-finish-sends-eof",
  .timeLimit(.minutes(1)),
)
struct LiveInputTransfersFramesAndFinishSendsEofTests {
  // @use-case:conversations.stdin.live-input-transfers-frames-and-finish-sends-eof#unit-tests.real-pipe
  @Test func `real pipe`() async throws {
    // The stdin a running process keeps open for a conversation, over a real
    // pipe, with the test reading where the child would.
    let run = try PipedRun()
    defer { run.close() }
    await run.start(stdin: nil, keepOpen: true)

    try await run.input.send(ConversationFrame(turn: 2, message: "雪\nline"))
    await run.input.close()

    let bytes = try await run.readStdinToEnd()
    let frame = try JSONDecoder().decode(ConversationFrame.self, from: bytes)
    #expect(frame.turn == 2)
    #expect(frame.message == "雪\nline")
    await #expect(throws: InputFailure.closed) {
      try await run.input.send(ConversationFrame(turn: 3, message: "late"))
    }
  }

  // @use-case:end conversations.stdin.live-input-transfers-frames-and-finish-sends-eof#unit-tests.real-pipe

  // @use-case:conversations.stdin.live-input-transfers-frames-and-finish-sends-eof#unit-tests.launch-keeps-input-and-frames-first-turn
  @Test func `launch keeps input and frames first turn`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [])
    let stage = LaunchStage(row: row)
    let handle = try await stage.launch(LaunchRequest(
      id: stage.id,
      intent: "conversation",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "first"),
      conversation: .streamJSON,
    ))
    _ = try await handle.settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.keepInputOpen)
    let framed = try ConversationFrame(turn: 1, message: DenialRule.ahead(of: "first")).bytes()
    #expect(spec.stdin == framed)
    #expect(await stage.records.read(stage.id)?.conversation?.turn == 1)
  }
  // @use-case:end conversations.stdin.live-input-transfers-frames-and-finish-sends-eof#unit-tests.launch-keeps-input-and-frames-first-turn
}
