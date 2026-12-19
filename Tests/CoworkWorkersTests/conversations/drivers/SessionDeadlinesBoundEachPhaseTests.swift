import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.drivers.session-deadlines-bound-each-phase", .timeLimit(.minutes(1)))
struct SessionDeadlinesBoundEachPhaseTests {
  // @use-case:conversations.drivers.session-deadlines-bound-each-phase#unit-tests.clock-bounds
  @Test(arguments: ["turn", "input_wait", "total"])
  func `clock bounds`(_ phase: String) async throws {
    let clock = ManualClock()
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.session = Session(
      protocolName: .streamJSON,
      args: [],
      turnSeconds: phase == "turn" ? 3 : nil,
      inputWaitSeconds: phase == "input_wait" ? 3 : nil,
      totalSeconds: phase == "total" ? 3 : nil,
    )
    let bytes = phase == "input_wait"
      ? Data("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false}\n".utf8) : Data()
    let stage = LaunchStage(
      row: row,
      script: .init(stdout: bytes, lingers: .seconds(60)),
      clock: clock,
    )
    let handle = try await stage.launch(interactive(stage))
    // A session timer takes its deadline when it is set, which is before the
    // launch returns or the awaiting phase is written, so turning the dial
    // after either reaches it whether or not it has parked yet.
    if phase == "input_wait" {
      try #require(await stage.records
        .until { $0.read(stage.id)?.conversation?.phase == .awaiting })
    }
    clock.advance(by: .seconds(4))
    try #require(await stage.records.until { $0.read(stage.id)?.ending != nil })
    #expect(await stage.records.read(stage.id)?.ending?.state == .timedOut)
    let reason = await stage.records.read(stage.id)?.ending?.reason
    #expect(reason == "session.\(phase)_expired")
    await handle.cancel()
  }

  // @use-case:end conversations.drivers.session-deadlines-bound-each-phase#unit-tests.clock-bounds

  // @use-case:conversations.drivers.session-deadlines-bound-each-phase#unit-tests.reply-cannot-renew-the-total-budget
  @Test func `reply cannot renew the total budget`() async throws {
    let clock = ManualClock()
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [],
      resumeArgs: ["{resume}", "{task}"],
      driver: "resume-per-turn",
      turnSeconds: 100,
      inputWaitSeconds: 100,
      totalSeconds: 9,
    )
    let spawner = MockSpawner(fallback: .init(stdout: Data("{\"session_id\":\"handle\"}\n".utf8)))
    let rig = SessionDriverRig(row: row, spawner: spawner, clock: clock)
    let handle = try await rig.launch()
    try #require(await rig.records.until { $0.read(rig.id)?.conversation?.phase == .awaiting })
    clock.advance(by: .seconds(6))
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "next"))
    try await (handle as? any ConversationInput)?.send(ConversationFrame(turn: 2, message: "next"))
    try #require(await rig.records.until { records in
      let journal = records.read(rig.id)?.conversation
      return journal?.turn == 2 && journal?.phase == .awaiting
    })
    clock.advance(by: .seconds(4))
    try #require(await rig.records.until { $0.read(rig.id)?.ending != nil })
    #expect(await rig.records.read(rig.id)?.ending?.reason == "session.total_expired")
    await handle.cancel()
  }

  // @use-case:end conversations.drivers.session-deadlines-bound-each-phase#unit-tests.reply-cannot-renew-the-total-budget

  // @use-case:conversations.drivers.session-deadlines-bound-each-phase#unit-tests.input-wait-does-not-charge-the-turn-and-reply-gets-a-new-turn
  @Test func `input wait does not charge the turn and reply gets A new turn`() async throws {
    let clock = ManualClock()
    var row = LaunchStage.minimalRow()
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [],
      resumeArgs: ["{resume}", "{task}"],
      driver: "resume-per-turn",
      turnSeconds: 3,
      inputWaitSeconds: 20,
    )
    let spawner = MockSpawner(scripts: [
      .init(stdout: Data("{\"session_id\":\"handle\"}\n".utf8)),
      .init(lingers: .seconds(60)),
    ])
    let rig = SessionDriverRig(row: row, spawner: spawner, clock: clock)
    let handle = try await rig.launch()
    try #require(await rig.records.until { $0.read(rig.id)?.conversation?.phase == .awaiting })
    // Ten seconds of a twenty-second input wait: had the wait been charged to
    // the three-second turn, the ending below would say so instead.
    clock.advance(by: .seconds(10))
    #expect(await rig.records.read(rig.id)?.ending == nil)
    _ = try await rig.records.converse(rig.id, .reply(expected: 1, text: "next"))
    try await (handle as? any ConversationInput)?.send(ConversationFrame(turn: 2, message: "next"))
    clock.advance(by: .seconds(4))
    try #require(await rig.records.until { $0.read(rig.id)?.ending != nil })
    #expect(await rig.records.read(rig.id)?.ending?.reason == "session.turn_expired")
    await handle.cancel()
  }
  // @use-case:end conversations.drivers.session-deadlines-bound-each-phase#unit-tests.input-wait-does-not-charge-the-turn-and-reply-gets-a-new-turn
}

private extension SessionDeadlinesBoundEachPhaseTests {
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
