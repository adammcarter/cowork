import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The workers here are Swift programs that write the real journal file cowork
/// prepared, at the path and with the token it handed them. The journal is
/// polled every 25 ms on the rig's clock: where a seal is written while the
/// worker lives, the test turns that clock once the poller is parked.
@Suite("conversations.drivers.journal-seals-the-turn", .timeLimit(.minutes(1)))
struct JournalSealsTheTurnTests {
  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.launches-receive-distinct-tokens-without-losing-arguments
  @Test func `launches receive distinct tokens without losing arguments`() async throws {
    var tokens: Set<String> = []
    for _ in 0 ..< 2 {
      let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
      let rig = try DriverWorkerRig(row: Self.row(), spawner: spawner)
      let handle = try await rig.launch()
      let spec = try #require(await spawner.specs.first)
      try tokens.insert(#require(spec.environment["COWORK_DECLARE_TOKEN"]))
      #expect(spec.arguments == ["--session"])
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
    let wrote = Tally()
    var selected = Self.row()
    selected.session = Session(
      protocolName: .streamJSON,
      args: ["--session"],
      driver: "cowork-session-v1",
      turnSeconds: phase == "turn" ? 3 : nil,
      inputWaitSeconds: phase == "input_wait" ? 3 : nil,
      totalSeconds: phase == "total" ? 3 : nil,
    )
    let evidence = phase == "turn" ? Self.nothing : Self.seal()
    let spawner = MockProgramSpawner(fallback: Self.worker(evidence, wrote: wrote))
    let rig = try DriverWorkerRig(row: selected, spawner: spawner, clock: clock)
    let handle = try await rig.launch()
    if phase != "turn" {
      let turns = try #require(await MockTurnNotices.watching(handle))
      await wrote.reach("wrote", 1)
      // The poller, and the total budget when there is one, are asleep.
      await Self.lap(clock, parked: phase == "total" ? 2 : 1) { _ = await turns.reached(turn: 1) }
      try #require(await turns.reached(turn: 1))
    }
    clock.advance(by: .seconds(4))
    try #require(await Self.ended(spawner))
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

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.a-journal-owns-two-turns-and-redacts-its-token
  @Test func `a journal owns two turns and redacts its token`() async throws {
    let clock = ManualClock()
    let wrote = Tally()
    let rig = try DriverWorkerRig(
      row: Self.row(),
      spawner: MockProgramSpawner(fallback: Self.echoing(wrote: wrote)),
      clock: clock,
    )
    let handle = try await rig.launch()
    let input = try #require(handle as? any ConversationInput)
    let turns = try #require(await MockTurnNotices.watching(handle))
    await wrote.reach("wrote", 1)
    await Self.lap(clock, parked: 2) { _ = await turns.reached(turn: 1) }
    try #require(await turns.reached(turn: 1))
    let journal = rig.root.url.appending(path: "dispatches/\(rig.id.value)/turns.jsonl")
    let attrs = try FileManager.default.attributesOfItem(atPath: journal.path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let contents = try Data(contentsOf: journal)
    let entry = try #require(try JSONSerialization.jsonObject(with: contents) as? [String: Any])
    let token = try #require(entry["token"] as? String)
    #expect(token.count >= 32)
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "雪\nnext"))
    try await input.send(ConversationFrame(turn: 2, message: "雪\nnext"))
    await wrote.reach("wrote", 2)
    await Self.lap(clock, parked: 2) { _ = await turns.reached(turn: 2) }
    try #require(await turns.reached(turn: 2))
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

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.a-journal-owns-two-turns-and-redacts-its-token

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
    let wrote = Tally()
    let spawner = MockProgramSpawner(fallback: Self.worker(Self.unsealed(kind), wrote: wrote))
    let rig = try DriverWorkerRig(row: Self.row(seconds: 3), spawner: spawner, clock: clock)
    let handle = try await rig.launch()
    let turns = try #require(await MockTurnNotices.watching(handle))
    await wrote.reach("wrote", 1)
    // Anything said on stdout has been judged once the reader asks for more.
    try await #require(spawner.handles.first).whenTaken()
    // One lap of the poller over the journal: the turn budget and the poller
    // are asleep, the dial turns, and the poller is asleep again only once it
    // has looked. A seal it believed would have reached the caller first.
    await Self.lap(clock, parked: 2) { _ = await turns.reached(turn: 1) }
    let believed = await finishesFirst {
      _ = await turns.reached(turn: 1)
    } before: {
      await clock.parked(atLeast: 2)
    }
    #expect(!believed)
    #expect(try await rig.records.read(rig.id)?.conversation?.phase != .awaiting)
    clock.advance(by: .seconds(4))
    try #require(await Self.ended(spawner))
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
    let evidence = outcome == "absent" ? Self.nothing : Self.seal(outcome: outcome)
    let rig = try DriverWorkerRig(
      row: Self.row(),
      spawner: MockProgramSpawner(fallback: Self.worker(evidence, wrote: Tally(), exits: true)),
    )
    let handle = try await rig.launch()
    #expect(try await handle.settled().state == (outcome == "succeeded" ? .succeeded : .failed))
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.exit-consumes-final-seal-and-refuses-missing-success

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.failed-live-seal-settles-without-eof
  @Test func `failed live seal settles without EOF`() async throws {
    #expect(try await Self.live(Self.seal(outcome: "failed")).state == .failed)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.failed-live-seal-settles-without-eof

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.oversized-journal-fails-boundedly
  @Test func `oversized journal fails boundedly`() async throws {
    let oversized: Evidence = { process in
      Self.append(Data(count: 1_048_577), toJournalOf: process)
    }
    #expect(try await Self.live(oversized).state == .failed)
  }

  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.oversized-journal-fails-boundedly

  // @use-case:conversations.drivers.journal-seals-the-turn#unit-tests.independent-journal-workers
  @Test(.soak) func `independent journal workers`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 12 {
        group.addTask { try await Self.sealsAndExits() }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end conversations.drivers.journal-seals-the-turn#unit-tests.independent-journal-workers
}

private extension JournalSealsTheTurnTests {
  /// What a worker leaves after reading its task: journal lines, stdout, or
  /// nothing.
  typealias Evidence = @Sendable (MockProgramHandle) async -> Void

  static let nothing: Evidence = { _ in }

  static func row(seconds: Int = 5) -> CLI {
    var row = LaunchStage.minimalRow()
    row.session = Session(
      protocolName: .streamJSON,
      args: ["--session"],
      driver: "cowork-session-v1",
      turnSeconds: seconds,
    )
    return row
  }

  /// A worker that reads its task, leaves `evidence`, says so on `wrote`,
  /// then exits at once or reads on until its stdin is closed.
  static func worker(
    _ evidence: @escaping Evidence,
    wrote: Tally,
    exits: Bool = false,
  ) -> MockProgramHandle.Program {
    { process in
      guard await process.readLine() != nil else { return .exited(10) }
      await evidence(process)
      wrote.add("wrote")
      if !exits {
        _ = await process.readToEnd()
      }
      return .exited(0)
    }
  }

  /// A worker that echoes each line and its own token to stdout, then seals
  /// that turn.
  static func echoing(wrote: Tally) -> MockProgramHandle.Program {
    { process in
      var turn = 0
      let token = process.spec.environment["COWORK_DECLARE_TOKEN"] ?? ""
      while let line = await process.readLine() {
        turn += 1
        await process.say(line + Data([10]))
        await process.say(Data((token + "\n").utf8))
        await seal(turn: String(turn))(process)
        wrote.add("wrote")
      }
      return .exited(0)
    }
  }

  /// A seal line in the journal, with the worker's own token unless told.
  static func seal(
    turn: String = "1",
    outcome: String = "succeeded",
    token: String? = nil,
    terminated: Bool = true,
  ) -> Evidence {
    { process in
      let token = token ?? process.spec.environment["COWORK_DECLARE_TOKEN"] ?? ""
      let line = #"{"turn":\#(turn),"outcome":"\#(outcome)","token":"\#(token)"}"#
      append(Data((line + (terminated ? "\n" : "")).utf8), toJournalOf: process)
    }
  }

  /// Evidence that is not a seal, each in its own way.
  static func unsealed(_ kind: String) -> Evidence {
    switch kind {
    case "wrong_token": seal(token: "wrong")
    case "future": seal(turn: "2")
    case "stale": seal(turn: "0")
    case "boolean": seal(turn: "true")
    case "outcome": seal(outcome: "blocked")
    case "partial": seal(terminated: false)
    case "stdout": { process in
        await process.say(Data(#"{"type":"result","subtype":"success","is_error":false}"#.utf8)
          + Data([10]))
      }
    default: { process in
        append(Data("invalid\n".utf8), toJournalOf: process)
      }
    }
  }

  /// Appends `bytes` to the journal cowork named in the worker's environment.
  static func append(_ bytes: Data, toJournalOf process: MockProgramHandle) {
    guard let path = process.spec.environment["COWORK_TURN_PATH"],
          let journal = FileHandle(forWritingAtPath: path)
    else { return }
    _ = try? journal.seekToEnd()
    try? journal.write(contentsOf: bytes)
    try? journal.close()
  }

  /// The ending of a worker that leaves `evidence` and stays alive, once the
  /// poller has had one lap at it.
  static func live(_ evidence: @escaping Evidence) async throws -> Ending {
    let clock = ManualClock()
    let wrote = Tally()
    let spawner = MockProgramSpawner(fallback: worker(evidence, wrote: wrote))
    let rig = try DriverWorkerRig(row: row(), spawner: spawner, clock: clock)
    let handle = try await rig.launch()
    await wrote.reach("wrote", 1)
    let process = try #require(await spawner.handles.first)
    await lap(clock, parked: 2) { _ = await process.whenEnded() }
    try #require(await process.whenEnded())
    return try await handle.settled()
  }

  /// Gives the poller one lap at the journal, unless `done` comes first: the
  /// poller looks once before its first sleep, so evidence written early can
  /// be read, and the turn budget it lifts gone, before the dial moves.
  static func lap(
    _ clock: ManualClock,
    parked: Int,
    unless done: @escaping @Sendable () async -> Void,
  ) async {
    if await finishesFirst({ await clock.parked(atLeast: parked) }, before: done) {
      clock.advance(by: .milliseconds(25))
    }
  }

  /// True once the worker has ended; false if the wait is cancelled first.
  static func ended(_ spawner: MockProgramSpawner) async -> Bool {
    guard await spawner.spawned(1), let process = await spawner.handles.first else {
      return false
    }
    return await process.whenEnded()
  }

  static func sealsAndExits() async throws {
    let rig = try DriverWorkerRig(
      row: row(),
      spawner: MockProgramSpawner(fallback: worker(seal(), wrote: Tally(), exits: true)),
    )
    let handle = try await rig.launch()
    #expect(try await handle.settled().state == .succeeded)
  }
}
