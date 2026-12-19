import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.drivers.interactive-requires-a-selected-driver")
struct InteractiveRequiresASelectedDriverTests {
  // @use-case:workers.drivers.interactive-requires-a-selected-driver#unit-tests.absent-driver-refused
  @Test func `absent driver refused`() async throws {
    let stage = LaunchStage()
    do {
      let handle = try await stage.launch(interactive(stage))
      await handle.cancel()
      Issue.record("interactive launch accepted without a session driver")
    } catch {
      #expect(error == .choice(.interactive(.noDriver)))
    }
    #expect(await stage.spawner.specs.isEmpty)
  }

  // @use-case:end workers.drivers.interactive-requires-a-selected-driver#unit-tests.absent-driver-refused

  // @use-case:workers.drivers.interactive-requires-a-selected-driver#unit-tests.unknown-driver-is-named
  @Test func `unknown driver is named`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [], driver: "unreviewed")
    let stage = LaunchStage(row: row)
    await #expect(throws: LaunchRefusal.choice(.interactive(.unknownDriver("unreviewed")))) {
      try await stage.launch(interactive(stage))
    }
    #expect(await stage.spawner.specs.isEmpty)
  }

  // @use-case:end workers.drivers.interactive-requires-a-selected-driver#unit-tests.unknown-driver-is-named

  // @use-case:workers.drivers.interactive-requires-a-selected-driver#unit-tests.one-shot-uses-ordinary-arguments
  @Test func `one shot uses ordinary arguments`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: ["session-only"])
    let stage = LaunchStage(row: row)
    _ = try await stage.launch().settled()
    #expect(await stage.spawner.specs.first?.arguments
      == ["-p", DenialRule.ahead(of: "do the thing")])
  }
  // @use-case:end workers.drivers.interactive-requires-a-selected-driver#unit-tests.one-shot-uses-ordinary-arguments
}

private extension InteractiveRequiresASelectedDriverTests {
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
