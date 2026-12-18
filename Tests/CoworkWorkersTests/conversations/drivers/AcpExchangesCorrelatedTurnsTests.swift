import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("conversations.drivers.acp-exchanges-correlated-turns")
struct AcpExchangesCorrelatedTurnsTests {
  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.acp-uses-each-session-deadline
  @Test(arguments: [
    "turn",
    "input_wait",
    "total",
  ])
  func `acp uses each session deadline`(_ phase: String) async throws {
    let clock = ManualClock()
    var selected = row(fault: phase == "turn" ? "wrong_id" : "")
    selected.session = try Session(
      protocolName: .acp,
      args: #require(selected.session).args,
      driver: "acp",
      turnSeconds: phase == "turn" ? 3 : nil,
      inputWaitSeconds: phase == "input_wait" ? 3 : nil,
      totalSeconds: phase == "total" ? 3 : nil,
    )
    let rig = try DriverWorkerRig(row: selected, clock: clock)
    let handle = try await rig.launch()
    if phase != "turn" {
      #expect(await rig.awaiting())
    }
    #expect(await eventually { clock.sleeping > 0 })
    clock.advance(by: .seconds(4))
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

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.real-acp-negotiates-and-completes-two-prompts
  @Test func `real acp negotiates and completes two prompts`() async throws {
    let rig = try DriverWorkerRig(row: row(), clock: ManualClock())
    let handle = try await rig.launch()
    let input = try #require(handle as? any ConversationInput)
    #expect(await rig.awaiting())
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "雪\nnext"))
    try await input.send(ConversationFrame(turn: 2, message: "雪\nnext"))
    #expect(await rig.awaiting())
    #expect(try await rig.records.read(rig.id)?.conversation?.turn == 2)
    _ = try await rig.records.converse(rig.id, .finish(expected: 2))
    await input.closeInput()
    #expect(try await handle.settled().state == .succeeded)
    // The transcript is the protocol the worker actually spoke, not the two
    // answers lifted out of it — both prompts are in there, in their frames.
    let transcript = try await String(
      decoding: rig.output.read(.stdout, of: rig.id).bytes, as: UTF8.self,
    )
    #expect(transcript.contains("jsonrpc"))
    #expect(transcript.components(separatedBy: "雪").count - 1 >= 2)
    // The exact shape the transcript used to have, pinned as absent: two
    // extracted answers and nothing else. Reverting would produce it again.
    #expect(transcript != "雪\n雪")
    #expect(!transcript.hasPrefix("雪"))
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.real-acp-negotiates-and-completes-two-prompts

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.protocol-faults-fail
  @Test(arguments: [
    "version",
    "rpc",
    "session",
    "stop",
    "oversized",
  ])
  func `protocol faults fail`(_ fault: String) async throws {
    let rig = try DriverWorkerRig(row: row(fault: fault), clock: ManualClock())
    let handle = try await rig.launch()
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
    let rig = try DriverWorkerRig(row: row(fault: fault), clock: clock)
    let handle = try await rig.launch()
    try await Task.sleep(for: .milliseconds(150))
    #expect(try await rig.records.read(rig.id)?.conversation?.phase != .awaiting)
    clock.advance(by: .seconds(10))
    #expect(try await handle.settled().state == .timedOut)
  }

  // @use-case:end conversations.drivers.acp-exchanges-correlated-turns#unit-tests.uncorrelated-response-cannot-complete

  // @use-case:conversations.drivers.acp-exchanges-correlated-turns#unit-tests.concurrent-acp-sessions
  @Test(.soak) func `concurrent acp sessions`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 8 {
        group.addTask {
          let rig = try DriverWorkerRig(row: row())
          let handle = try await rig.launch()
          #expect(await rig.awaiting())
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
  func row(fault: String = "") -> CLI {
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    row.output = .streamJSONResult
    let script = """
    IFS= read -r line || exit 10
    case "$line" in *'"method":"initialize"'*) ;; *) exit 11;; esac
    printf '%s\\n' '{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":\(fault == "version" ? 99 :
      1),"agentCapabilities":{},"authMethods":[]}}'
    IFS= read -r line || exit 12
    case "$line" in *'"method":"session/new"'*) ;; *) exit 13;; esac
    printf '%s\\n' '{"jsonrpc":"2.0","id":1,"result":{"sessionId":"\(fault == "session" ? "" :
      "session")"}}'
    n=1
    while IFS= read -r line; do
      case "$line" in *'"method":"session/prompt"'*) ;; *) exit 14;; esac
      n=$((n+1))
      \(fault == "oversized" ? "/bin/dd if=/dev/zero bs=1048577 count=1 2>/dev/null; continue" : "")
      printf '%s\\n' '{"jsonrpc":"2.0","method":"session/update",\
    "params":{"sessionId":"session","update":{"sessionUpdate":"agent_message_chunk",\
    "content":{"type":"text","text":"雪"}}}}'
      \(response(fault))
    done
    """
    row.session = Session(
      protocolName: .acp,
      args: [
        "-c",
        script,
      ],
      driver: "acp",
      turnSeconds: 5,
    )
    return row
  }

  func response(_ fault: String) -> String {
    if fault ==
      "rpc"
    {
      return #"printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32602,"message":"bad"}}\n' "$n""#
    }
    if fault ==
      "notification"
    {
      return #"printf '{"jsonrpc":"2.0","method":"notice","result":{"stopReason":"end_turn"}}\n'"#
    }
    let reason = fault == "stop" ? "refusal" : "end_turn"
    let id = fault == "wrong_id" ? "99" : "$n"
    let redirect = fault == "stderr" ? ">&2" : ""
    return #"printf '{"jsonrpc":"2.0","id":%s,"result":{"stopReason":"\#(reason)"}}\n' "\#(id)" "#
      + redirect
  }
}
