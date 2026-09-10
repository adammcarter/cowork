//: @use-case:workers.drivers.interactive_requires_a_selected_driver
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.drivers.interactive_requires_a_selected_driver")
struct InteractiveRequiresASelectedDriverTests {
  @Test func `absent driver refused`() async throws {
    let stage = LaunchStage()
    do {
      let handle = try await stage.launch(interactive(stage))
      await handle.cancel()
      Issue.record("interactive launch accepted without a session driver")
    } catch { #expect(String(describing: error).contains("interactive.no_driver")) }
    #expect(await stage.spawner.specs.isEmpty)
  }

  @Test func `unknown driver is named`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [], driver: "unreviewed")
    let stage = LaunchStage(row: row)
    await #expect(throws: LaunchRefusal.invalidChoice("interactive.unknown_driver: unreviewed")) {
      try await stage.launch(interactive(stage))
    }
    #expect(await stage.spawner.specs.isEmpty)
  }

  @Test func `one shot uses ordinary arguments`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: ["session-only"])
    let stage = LaunchStage(row: row)
    _ = try await stage.launch().settled()
    #expect(await stage.spawner.specs.first?.arguments
      == ["-p", DenialRule.ahead(of: "do the thing")])
  }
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

//: @use-case:end workers.drivers.interactive_requires_a_selected_driver
