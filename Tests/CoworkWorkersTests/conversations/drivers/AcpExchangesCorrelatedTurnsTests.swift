import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("conversations.drivers.acp-exchanges-correlated-turns", .timeLimit(.minutes(1)))
struct AcpExchangesCorrelatedTurnsTests {
  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.acp-uses-each-session-deadline
  @Test(arguments: [
    "turn",
    "input_wait",
    "total",
  ])
  func `acp uses each session deadline`(_ phase: String) async throws {
    let clock = ManualClock()
    var selected = Self.row()
    selected.session = Session(
      protocolName: .acp,
      args: [],
      driver: "acp",
      turnSeconds: phase == "turn" ? 3 : nil,
      inputWaitSeconds: phase == "input_wait" ? 3 : nil,
      totalSeconds: phase == "total" ? 3 : nil,
    )
    let stage = try Stage(row: selected, fault: phase == "turn" ? "wrong_id" : "", clock: clock)
    let handle = try await stage.launch()
    if phase != "turn" {
      try #require(await stage.awaits(turn: 1))
    }
    // The timer took its deadline when it was set, before the launch returned
    // or the awaiting phase was written.
    clock.advance(by: .seconds(4))
    try #require(await stage.ended())
    #expect(try await handle.settled().reason == "session.\(phase)_expired")
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.acp-uses-each-session-deadline

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.split-replies-preserve-text-and-correlate-completion
  @Test func `split replies preserve text and correlate completion`() async throws {
    let completion = Data(#"{"jsonrpc":"2.0","id":2,"result":{"stopReason":"end_turn"}}"#.utf8)
      + Data([10])
    for split in 0 ... completion.count {
      let worker = MockProtocolWorker()
      let driver = ACPSessionDriver(task: "雪\nfirst", cwd: "/tmp")
      let source: any SessionResultReading = driver
      _ = try await source.receive(
        Data(#"{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":1}}"#.utf8)
          + Data([10]),
        current: worker,
      )
      _ = try await source.receive(
        Data(#"{"jsonrpc":"2.0","id":1,"result":{"sessionId":"s"}}"#.utf8)
          + Data([10]),
        current: worker,
      )
      let writes = await worker.writes
      let prompt = try #require(try JSONSerialization.jsonObject(with: writes[1]) as? [String: Any])
      let params = try #require(prompt["params"] as? [String: Any])
      #expect((params["prompt"] as? [[String: String]])?.first?["text"] == "雪\nfirst")
      let head = try await source.receive(completion.prefix(split), current: worker)
      let tail = try await source.receive(completion.dropFirst(split), current: worker)
      #expect((head ?? tail) == SessionTurnResult(turn: 1, succeeded: true))
      #expect(try await source.receive(completion, current: worker) == nil)
      await driver.close(worker)
      #expect(await worker.closed)
    }
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.split-replies-preserve-text-and-correlate-completion

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.permission-cancels-and-unsupported-methods-return-errors
  @Test func `permission cancels and unsupported methods return errors`() async throws {
    let worker = MockProtocolWorker()
    let source: any SessionResultReading = ACPSessionDriver(task: "first", cwd: "/tmp")
    let requests = [
      #"{"jsonrpc":"2.0","id":"p","method":"session/request_permission","params":{}}"#,
      #"{"jsonrpc":"2.0","id":"f","method":"fs/read_text_file","params":{}}"#,
    ]
    for request in requests {
      #expect(try await source.receive(Data((request + "\n").utf8), current: worker) == nil)
    }
    let writes = await worker.writes
    #expect(String(decoding: writes[0], as: UTF8.self).contains("cancelled"))
    #expect(String(decoding: writes[1], as: UTF8.self).contains("-32601"))
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.permission-cancels-and-unsupported-methods-return-errors

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.acp-negotiates-and-completes-two-prompts
  @Test func `acp negotiates and completes two prompts`() async throws {
    let stage = try Stage(row: Self.row())
    let rig = stage.rig
    let handle = try await stage.launch()
    let input = try #require(handle as? any ConversationInput)
    try #require(await stage.awaits(turn: 1))
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "雪\nnext"))
    try await input.send(ConversationFrame(turn: 2, message: "雪\nnext"))
    try #require(await stage.awaits(turn: 2))
    _ = try await rig.records.converse(rig.id, .finish(expected: 2))
    await input.closeInput()
    #expect(try await handle.settled().state == .succeeded)
    // The transcript is the protocol the worker actually spoke, not the two
    // answers lifted out of it — both prompts are in there, in their frames.
    let transcript = await String(
      decoding: rig.output.read(.stdout, of: rig.id).bytes, as: UTF8.self,
    )
    #expect(transcript.contains("jsonrpc"))
    #expect(transcript.components(separatedBy: "雪").count - 1 >= 2)
    // The exact shape the transcript used to have, pinned as absent: two
    // extracted answers and nothing else. Reverting would produce it again.
    #expect(transcript != "雪\n雪")
    #expect(!transcript.hasPrefix("雪"))
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.acp-negotiates-and-completes-two-prompts

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.protocol-faults-fail
  @Test(arguments: [
    "version",
    "rpc",
    "session",
    "stop",
    "oversized",
  ])
  func `protocol faults fail`(_ fault: String) async throws {
    let stage = try Stage(row: Self.row(), fault: fault)
    let handle = try await stage.launch()
    try #require(await stage.ended())
    #expect(try await handle.settled().state == .failed)
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.protocol-faults-fail

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.uncorrelated-response-cannot-complete
  @Test(arguments: [
    "wrong_id",
    "stderr",
    "notification",
  ])
  func `uncorrelated response cannot complete`(_ fault: String) async throws {
    let clock = ManualClock()
    let stage = try Stage(row: Self.row(), fault: fault, clock: clock)
    let rig = stage.rig
    let handle = try await stage.launch()
    // The worker says one more update after its uncorrelated response. Events
    // are taken in order, so once that update is in the transcript the
    // response before it has been read, and judged, in full.
    try #require(await rig.output.until { output in
      String(decoding: output.read(.stdout, of: rig.id).bytes, as: UTF8.self)
        .contains(Self.barrier)
    })
    #expect(await rig.records.read(rig.id)?.conversation?.phase != .awaiting)
    clock.advance(by: .seconds(10))
    try #require(await stage.ended())
    #expect(try await handle.settled().state == .timedOut)
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.uncorrelated-response-cannot-complete

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.concurrent-acp-sessions
  @Test(.soak) func `concurrent acp sessions`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 8 {
        group.addTask {
          let stage = try Stage(row: Self.row())
          let handle = try await stage.launch()
          #expect(await stage.awaits(turn: 1))
          await (handle as? any ConversationInput)?.closeInput()
          #expect(try await handle.settled().state == .succeeded)
        }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.concurrent-acp-sessions
}

private extension AcpExchangesCorrelatedTurnsTests {
  /// Said by the worker after an uncorrelated response, as a barrier.
  static let barrier = "barrier-after-the-response"

  /// One ACP session over a worker played by `worker(fault:)`, in a real
  /// workspace directory, on the memory stores.
  struct Stage {
    let workspace: TemporaryRoot
    let spawner: MockProgramSpawner
    let rig: SessionDriverRig

    init(row: CLI, fault: String = "", clock: ManualClock = ManualClock()) throws {
      workspace = try TemporaryRoot()
      spawner = MockProgramSpawner(fallback: AcpExchangesCorrelatedTurnsTests.worker(
        fault: fault,
      ))
      rig = SessionDriverRig(row: row, spawner: spawner, clock: clock)
    }

    func launch() async throws -> any LaunchHandle {
      try await rig.launch(task: "first 雪\nline", workspace: workspace.url.path)
    }

    /// True once the worker has ended, stopped by cowork or on its own; false
    /// if the wait is cancelled first.
    func ended() async -> Bool {
      guard await spawner.spawned(1), let process = await spawner.handles.first else {
        return false
      }
      return await process.whenEnded()
    }

    /// True once the session is durably awaiting the caller after `turn`.
    func awaits(turn: Int) async -> Bool {
      await rig.records.until { records in
        let journal = records.read(rig.id)?.conversation
        return journal?.phase == .awaiting && journal?.turn == turn
      }
    }
  }

  static func row() -> CLI {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.session = Session(
      protocolName: .acp,
      args: [],
      driver: "acp",
      turnSeconds: 5,
    )
    return row
  }

  /// An ACP agent: it negotiates, then answers each prompt with one update
  /// and a response, each spoiled the way `fault` names. It fails with the
  /// exit codes the shell agent it replaced used.
  static func worker(fault: String) -> MockProgramHandle.Program {
    { process in
      guard let initialize = await process.readLine() else { return .exited(10) }
      guard text(initialize).contains(#""method":"initialize""#) else { return .exited(11) }
      await process.say(line(#"{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":"#
          + (fault == "version" ? "99" : "1") + #","agentCapabilities":{},"authMethods":[]}}"#))
      guard let new = await process.readLine() else { return .exited(12) }
      guard text(new).contains(#""method":"session/new""#) else { return .exited(13) }
      await process.say(line(#"{"jsonrpc":"2.0","id":1,"result":{"sessionId":""#
          + (fault == "session" ? "" : "session") + #""}}"#))
      var prompt = 1
      while let request = await process.readLine() {
        guard text(request).contains(#""method":"session/prompt""#) else { return .exited(14) }
        prompt += 1
        if fault == "oversized" {
          await process.say(Data(count: 1_048_577))
          continue
        }
        await process.say(update("雪"))
        await respond(to: prompt, fault: fault, on: process)
      }
      return .exited(0)
    }
  }

  static func respond(to prompt: Int, fault: String, on process: MockProgramHandle) async {
    switch fault {
    case "rpc":
      await process.say(line(#"{"jsonrpc":"2.0","id":\#(prompt),"#
          + #""error":{"code":-32602,"message":"bad"}}"#))
    case "notification":
      await process.say(line(#"{"jsonrpc":"2.0","method":"notice","#
          + #""result":{"stopReason":"end_turn"}}"#))
    default:
      let reason = fault == "stop" ? "refusal" : "end_turn"
      let id = fault == "wrong_id" ? 99 : prompt
      await process.say(
        line(#"{"jsonrpc":"2.0","id":\#(id),"result":{"stopReason":"\#(reason)"}}"#),
        on: fault == "stderr" ? .stderr : .stdout,
      )
    }
    if ["wrong_id", "stderr", "notification"].contains(fault) {
      await process.say(update(barrier))
    }
  }

  static func update(_ text: String) -> Data {
    line(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"session","#
      + #""update":{"sessionUpdate":"agent_message_chunk","#
      + #""content":{"type":"text","text":""# + text + #""}}}}"#)
  }

  static func line(_ text: String) -> Data {
    Data((text + "\n").utf8)
  }

  static func text(_ bytes: Data) -> String {
    String(decoding: bytes, as: UTF8.self)
  }
}
