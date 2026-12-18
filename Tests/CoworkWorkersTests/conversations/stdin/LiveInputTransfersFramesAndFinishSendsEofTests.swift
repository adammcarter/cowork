import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.stdin.live-input-transfers-frames-and-finish-sends-eof")
struct LiveInputTransfersFramesAndFinishSendsEofTests {
  // @use-case:conversations.stdin.live-input-transfers-frames-and-finish-sends-eof#unit-tests.real-pipe
  @Test func `real pipe`() async throws {
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/cat", arguments: [], environment: [:], keepInputOpen: true,
    ))
    let input = try #require(process as? any ConversationInput)
    try await input.send(ConversationFrame(turn: 2, message: "雪\nline"))
    await input.closeInput()
    var bytes = Data()
    var status: Int32?
    for await event in process.events {
      if case let .output(.stdout, data) = event {
        bytes.append(data)
      }
      if case let .exited(code) = event {
        status = code
      }
    }
    #expect(status == 0)
    let frame = try JSONDecoder().decode(ConversationFrame.self, from: bytes)
    #expect(frame.turn == 2)
    #expect(frame.message == "雪\nline")
    await #expect(throws: InputFailure.closed) {
      try await input.send(ConversationFrame(turn: 3, message: "late"))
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
