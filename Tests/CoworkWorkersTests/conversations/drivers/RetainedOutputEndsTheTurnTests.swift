import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("conversations.drivers.retained-output-ends-the-turn", .timeLimit(.minutes(1)))
struct RetainedOutputEndsTheTurnTests {
  // @use-case:conversations.drivers.retained-output-ends-the-turn#unit-tests.codex-completion-commits-the-last-message-at-every-split
  @Test func `codex completion commits the last message at every split`() {
    let message = #"{"type":"item.completed","item":{"type":"agent_message","text":"雪"}}"# + "\n"
    let end = Data("{\"type\":\"turn.completed\"}\n".utf8)
    for split in 0 ... end.count {
      var capture = WorkerCapture(mode: .streamJSONResult, sessionProtocol: .streamJSON)
      var transcript = Data()

      // An agent_message alone does not end the turn, and its bytes are in the
      // transcript the moment they arrive rather than waiting for one to.
      transcript.append(capture.consume(Data(message.utf8), stream: .stdout))
      #expect(capture.boundaries == 0)
      #expect(transcript == Data(message.utf8))

      // turn.completed ends it, however the frame is split across reads.
      transcript.append(capture.consume(end.prefix(split), stream: .stdout))
      transcript.append(capture.consume(end.dropFirst(split), stream: .stdout))
      #expect(capture.boundaries == 1)
      #expect(transcript == Data(message.utf8) + end)

      let late = Data(message.replacingOccurrences(of: "雪", with: "late").utf8)
      transcript.append(capture.consume(late, stream: .stdout))
      #expect(capture.finish()[.stdout]?.isEmpty == true)
      #expect(transcript == Data(message.utf8) + end + late)

      capture.beginTurn()
      #expect(capture.boundaries == 0)
      // A fresh turn counts its own boundary and adds nothing of its own to
      // the transcript beyond the bytes that crossed it.
      let next = capture.consume(end, stream: .stdout)
      #expect(next == end)
      #expect(capture.boundaries == 1)
    }
  }

  // @use-case:end conversations.drivers.retained-output-ends-the-turn#unit-tests.codex-completion-commits-the-last-message-at-every-split

  // @use-case:conversations.drivers.retained-output-ends-the-turn#unit-tests.parsed-boundary
  @Test func `parsed boundary`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: ["--session"])
    row.output = .streamJSONResult
    let stage = LaunchStage(row: row, script: .init(
      stdout: Data(
        "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"done\"}\n"
          .utf8,
      ),
      lingers: .seconds(60),
    ))
    let handle = try await stage.launch(interactive(stage))
    try #require(await stage.records.until { $0.read(stage.id)?.conversation?.phase == .awaiting })
    #expect(await stage.spawner.specs.first?.arguments == ["--session"])
    await handle.cancel()
  }

  // @use-case:end conversations.drivers.retained-output-ends-the-turn#unit-tests.parsed-boundary

  // @use-case:conversations.drivers.retained-output-ends-the-turn#unit-tests.a-retained-worker-takes-two-turns-over-its-stdin
  @Test(arguments: [
    [#"{"type":"result","subtype":"success","is_error":false,"result":"answer"}"#],
    [
      #"{"type":"item.completed","item":{"type":"agent_message","text":"answer"}}"#,
      #"{"type":"turn.completed"}"#,
    ],
  ])
  func `a retained worker takes two turns over its stdin`(frames: [String]) async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.session = Session(protocolName: .streamJSON, args: [])
    let printed = Data(frames.map { $0 + "\n" }.joined().utf8)
    // One process for the whole session: it answers every line it reads with
    // the same frames, and ends when its stdin is closed.
    let spawner = MockProgramSpawner { process in
      while await process.readLine() != nil {
        await process.say(printed)
      }
      return .exited(0)
    }
    let rig = SessionDriverRig(row: row, spawner: spawner)
    let handle = try await rig.launch()
    let input = try #require(handle as? any ConversationInput)
    let turns = try #require(await MockTurnNotices.watching(handle))
    try #require(await turns.reached(turn: 1))
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "雪\nnext"))
    try await input.send(ConversationFrame(turn: 2, message: "雪\nnext"))
    try #require(await turns.reached(turn: 2))
    #expect(await rig.records.read(rig.id)?.conversation?.turn == 2)
    _ = try await rig.records.converse(rig.id, .finish(expected: 2))
    await input.closeInput()
    #expect(try await handle.settled().state == .succeeded)
    #expect(await spawner.specs.count == 1, "one process carried both turns")
    #expect(await rig.output.read(.stdout, of: rig.id).bytes == printed + printed)
  }

  // @use-case:end conversations.drivers.retained-output-ends-the-turn#unit-tests.a-retained-worker-takes-two-turns-over-its-stdin

  // @use-case:conversations.drivers.retained-output-ends-the-turn#unit-tests.only-parsed-final-frames
  @Test(arguments: [SessionProtocol.streamJSON, .mcp, .acp])
  func `only parsed final frames`(_ format: SessionProtocol) {
    let valid = switch format {
    case .streamJSON:
      #"{"type":"result","subtype":"success","is_error":false,"result":"ok"}"#
    case .mcp:
      #"{"jsonrpc":"2.0","id":1,"result":{"content":[]}}"#
    case .acp:
      #"{"jsonrpc":"2.0","id":1,"result":{"stopReason":"end_turn"}}"#
    }
    for split in 0 ... valid.utf8.count {
      var capture = WorkerCapture(sessionProtocol: format)
      _ = capture.consume(Data((valid + "\n").utf8), stream: .stderr)
      #expect(capture.boundaries == 0)
      let bytes = Data((valid + "\n").utf8)
      _ = capture.consume(bytes.prefix(split), stream: .stdout)
      #expect(capture.boundaries == 0)
      _ = capture.consume(bytes.dropFirst(split), stream: .stdout)
      #expect(capture.boundaries == (format == .streamJSON ? 1 : 0))
    }
    var capture = WorkerCapture(sessionProtocol: format)
    _ = capture.consume(Data("bad json\n{}\n{\"method\":\"result\"}\n".utf8), stream: .stdout)
    #expect(capture.boundaries == 0)
  }

  // @use-case:end conversations.drivers.retained-output-ends-the-turn#unit-tests.only-parsed-final-frames

  // @use-case:conversations.drivers.retained-output-ends-the-turn#unit-tests.run-uses-the-driver-protocol
  @Test func `run uses the driver protocol`() async throws {
    let stage = LaunchStage()
    var record = Record(
      id: stage.id,
      backend: "c",
      intent: "driver fake",
      origin: Origin(session: "s"),
      startedAt: Date(),
    )
    var journal = ConversationJournal()
    try journal.apply(.begin)
    record.conversation = journal
    try await stage.records.create(record)
    try await stage.output.create(stage.id)
    let process = try await MockSpawner(fallback: .init(lingers: .seconds(60))).spawn(
      ProcessSpec(executable: "/unused", arguments: [], environment: [:]),
    )
    let driver = MockSessionDriver()
    let run = Run(
      id: stage.id,
      handle: process,
      settler: Settler(
        id: stage.id,
        records: stage.records,
        output: stage.output,
        files: stage.files,
      ),
      output: stage.output,
      records: stage.records,
      driver: driver,
    )
    await run.follow(timeout: nil, clock: ManualClock())
    await run.reachedTurnBoundary()
    _ = try await stage.records.converse(stage.id, .reply(expected: 1, text: "next"))
    try await run.send(ConversationFrame(turn: 2, message: "next"))
    #expect(await driver.frames == [ConversationFrame(turn: 2, message: "next")])
    await run.closeInput()
    #expect(await driver.closes == 1)
    await run.cancel()
  }
  // @use-case:end conversations.drivers.retained-output-ends-the-turn#unit-tests.run-uses-the-driver-protocol
}

private extension RetainedOutputEndsTheTurnTests {
  func interactive(_ stage: LaunchStage) -> LaunchRequest {
    LaunchRequest(
      id: stage.id,
      intent: "drivers",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first"),
      conversation: .streamJSON,
    )
  }
}
