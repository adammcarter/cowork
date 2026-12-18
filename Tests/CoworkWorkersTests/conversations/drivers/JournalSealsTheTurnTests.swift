import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("conversations.drivers.journal-seals-the-turn")
struct JournalSealsTheTurnTests {
  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.launches-receive-distinct-tokens-without-losing-arguments
  @Test func `launches receive distinct tokens without losing arguments`() async throws {
    var tokens: Set<String> = []
    for _ in 0 ..< 2 {
      let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
      let rig = try DriverWorkerRig(row: row(script: "unused"), spawner: spawner)
      let handle = try await rig.launch()
      let spec = try #require(await spawner.specs.first)
      try tokens.insert(#require(spec.environment["COWORK_DECLARE_TOKEN"]))
      #expect(spec.arguments == [
        "-c",
        "unused",
      ])
      #expect(spec.keepInputOpen)
      let frame = try JSONDecoder().decode(ConversationFrame.self, from: #require(spec.stdin))
      #expect(frame == ConversationFrame(
        turn: 1, message: DenialRule.ahead(of: "first 雪\nline"),
      ))
      await handle.cancel()
    }
    #expect(tokens.count == 2)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.launches-receive-distinct-tokens-without-losing-arguments

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.journal-uses-each-session-deadline
  @Test(arguments: [
    "turn",
    "input_wait",
    "total",
  ])
  func `journal uses each session deadline`(_ phase: String) async throws {
    let clock = ManualClock()
    let command = phase == "turn" ? ":" : seal()
    var selected = row(script: "read -r line\n\(command)\nwhile read -r line; do :; done")
    selected.session = try Session(
      protocolName: .streamJSON,
      args: #require(selected.session).args,
      driver: "cowork-session-v1",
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

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.journal-uses-each-session-deadline

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.driver-uses-the-journal-protocol-fake
  @Test func `driver uses the journal protocol fake`() async throws {
    let result = SessionTurnResult(turn: 1, succeeded: false)
    let journal = MockTurnJournal([result])
    let driver: any SessionDriving = JournalSessionDriver(journal: journal)
    let source = try #require(driver as? any SessionResultReading)
    #expect(try await source.poll(turn: 1) == result)
    #expect(try await source.poll(turn: 2) == nil)
    #expect(await journal.reads == [
      1,
      2,
    ])
    #expect(!driver.processPerTurn)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.driver-uses-the-journal-protocol-fake

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.partial-seal-needs-lf-and-future-entries-are-discarded
  @Test func `partial seal needs LF and future entries are discarded`() async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "journal")
    #expect(FileManager.default.createFile(
      atPath: path.path,
      contents: Data(),
      attributes: [.posixPermissions: 0o600],
    ))
    let reader: any TurnJournalReading = try FileTurnJournal(path: path.path, token: "secret")
    let writer = try FileHandle(forWritingTo: path)
    defer { try? writer.close() }
    let line = Data(#"{"turn":1,"outcome":"succeeded","token":"secret"}"#.utf8)
    for byte in line {
      try writer.write(contentsOf: Data([byte]))
      #expect(try await reader.result(turn: 1) == nil)
    }
    try writer.write(contentsOf: Data("\n".utf8))
    #expect(try await reader.result(turn: 1)?.succeeded == true)
    try writer.write(contentsOf: Data(#"{"turn":2,"outcome":"succeeded","token":"secret"}"#.utf8))
    try writer.write(contentsOf: Data("\n".utf8))
    _ = try await reader.result(turn: 1)
    #expect(try await reader.result(turn: 2) == nil)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.partial-seal-needs-lf-and-future-entries-are-discarded

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.real-journal-owns-two-turns-and-redacts-its-token
  @Test func `real journal owns two turns and redacts its token`() async throws {
    let rig = try DriverWorkerRig(row: row(script: """
    n=0
    while IFS= read -r line; do
      n=$((n+1))
      printf '%s\\n' "$line"
      printf '%s\\n' "$COWORK_DECLARE_TOKEN"
      printf '{"turn":%s,"outcome":"succeeded","token":"%s"}\\n' \
        "$n" "$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH"
    done
    """))
    let handle = try await rig.launch()
    let input = try #require(handle as? any ConversationInput)
    #expect(await rig.awaiting())
    let journal = rig.root.url.appending(path: "dispatches/\(rig.id.value)/turns.jsonl")
    let attrs = try FileManager.default.attributesOfItem(atPath: journal.path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let contents = try Data(contentsOf: journal)
    let entry = try #require(try JSONSerialization.jsonObject(with: contents) as? [String: Any])
    let token = try #require(entry["token"] as? String)
    #expect(token.count >= 32)
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "雪\nnext"))
    try await input.send(ConversationFrame(turn: 2, message: "雪\nnext"))
    #expect(await rig.awaiting())
    #expect(try await rig.records.read(rig.id)?.conversation?.turn == 2)
    _ = try await rig.records.converse(rig.id, .finish(expected: 2))
    await input.closeInput()
    #expect(try await handle.settled().state == .succeeded)
    let output = try await String(
      decoding: rig.output.read(.stdout, of: rig.id).bytes,
      as: UTF8.self,
    )
    #expect(!output.contains(token))
    #expect(output.contains("\\nnext"))
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.real-journal-owns-two-turns-and-redacts-its-token

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.unsealed-evidence-never-awaits
  @Test(arguments: [
    "wrong_token",
    "future",
    "stale",
    "boolean",
    "malformed",
    "outcome",
    "partial",
    "stdout",
  ])
  func `unsealed evidence never awaits`(_ kind: String) async throws {
    let clock = ManualClock()
    let command = switch kind {
    case "wrong_token":
      #"printf '{"turn":1,"outcome":"succeeded","token":"wrong"}\n' "#
        + #">> "$COWORK_TURN_PATH""#
    case "future": seal(turn: "2")
    case "stale": seal(turn: "0")
    case "boolean": seal(turn: "true")
    case "outcome": seal(outcome: "blocked")
    case "partial": seal().replacingOccurrences(of: "}\\n", with: "}")
    case "stdout": #"printf '{"type":"result","subtype":"success","is_error":false}\n'"#
    default: #"printf 'invalid\n' >> "$COWORK_TURN_PATH""#
    }
    let rig = try DriverWorkerRig(
      row: row(script: "read -r line\n\(command)\nwhile read -r line; do :; done", seconds: 3),
      clock: clock,
    )
    let handle = try await rig.launch()
    try await Task.sleep(for: .milliseconds(100))
    #expect(try await rig.records.read(rig.id)?.conversation?.phase != .awaiting)
    #expect(await eventually { clock.sleeping > 0 })
    clock.advance(by: .seconds(4))
    #expect(try await handle.settled().state == .timedOut)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.unsealed-evidence-never-awaits

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.exit-consumes-final-seal-and-refuses-missing-success
  @Test(arguments: [
    "succeeded",
    "failed",
    "absent",
  ])
  func `exit consumes final seal and refuses missing success`(_ outcome: String) async throws {
    let command = outcome == "absent" ? ":" : seal(outcome: outcome)
    let rig = try DriverWorkerRig(
      row: row(script: "read -r line\n\(command)"),
      clock: ManualClock(),
    )
    let handle = try await rig.launch()
    #expect(try await handle.settled().state == (outcome == "succeeded" ? .succeeded : .failed))
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.exit-consumes-final-seal-and-refuses-missing-success

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.failed-live-seal-settles-without-eof
  @Test func `failed live seal settles without EOF`() async throws {
    let rig =
      try DriverWorkerRig(
        row: row(
          script: "read -r line\n\(seal(outcome: "failed"))\nwhile read -r line; do :; done",
        ),
      )
    let handle = try await rig.launch()
    #expect(try await handle.settled().state == .failed)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.failed-live-seal-settles-without-eof

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.oversized-journal-fails-boundedly
  @Test func `oversized journal fails boundedly`() async throws {
    let rig =
      try DriverWorkerRig(
        row: row(
          script: #"read -r line; /bin/dd if=/dev/zero bs=1048577 count=1 2>/dev/null "#
            + #">> "$COWORK_TURN_PATH"; while read -r line; do :; done"#,
        ),
      )
    let handle = try await rig.launch()
    #expect(try await handle.settled().state == .failed)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.oversized-journal-fails-boundedly

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.independent-journal-workers
  @Test(.soak) func `independent journal workers`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 12 {
        group.addTask { try await realSeal() }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.independent-journal-workers
}

private extension JournalSealsTheTurnTests {
  func row(script: String, seconds: Int = 5) -> CLI {
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    row.session = Session(
      protocolName: .streamJSON,
      args: [
        "-c",
        script,
      ],
      driver: "cowork-session-v1",
      turnSeconds: seconds,
    )
    return row
  }

  func seal(turn: String = "1", outcome: String = "succeeded") -> String {
    #"printf '{"turn":\#(turn),"outcome":"\#(outcome)","token":"%s"}\n' "#
      + #""$COWORK_DECLARE_TOKEN" >> "$COWORK_TURN_PATH""#
  }

  func realSeal() async throws {
    let rig = try DriverWorkerRig(row: row(script: "read -r line\n\(seal())"))
    let handle = try await rig.launch()
    #expect(try await handle.settled().state == .succeeded)
  }
}
