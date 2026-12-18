import CoworkConfig
import CoworkDaemon
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.followup-inherits-launch-choices")
struct FollowupInheritsLaunchChoicesTests {
  // @use-case:conversations.followup.followup-inherits-launch-choices#unit-tests.inherits-and-overrides
  @Test func `inherits and overrides`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor()
    let next = try await stage.records.followUp(
      record.id,
      request: stage.request(seed: 2),
      configuration: stage.configuration,
    )
    #expect(next.inheritanceProven)
    #expect(next.request.invocation.model == "m")
    #expect(next.request.invocation.effort == "deep")
    #expect(next.request.invocation.workspace == "/prior")
    #expect(next.request.toolServers == [ToolServerRequest(
      name: "search",
      environment: ["A": "B"],
    )])
    #expect(next.request.standingText == nil)
    #expect(next.request.tags?.isEmpty == true)
    #expect(next.request.inheritedStandingPresence == true)
    let override = try await stage.records.followUp(
      record.id,
      request: stage
        .request(seed: 3, model: "new", effort: "light", workspace: "/new", toolServers: []),
      configuration: stage.configuration,
    )
    #expect(override.request.invocation.model == "new")
    #expect(override.request.invocation.effort == "light")
    #expect(override.request.invocation.workspace == "/new")
    #expect(override.request.toolServers.isEmpty)
    #expect(await stage.records.read(record.id) == record)
  }

  // @use-case:end conversations.followup.followup-inherits-launch-choices#unit-tests.inherits-and-overrides

  // @use-case:conversations.followup.followup-inherits-launch-choices#unit-tests.torn-down-refuses
  @Test func `torn down refuses`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor(tornDown: true)
    await #expect(throws: ConversationFailure.predecessorTornDown) {
      try await stage.records.followUp(
        record.id,
        request: stage.request(seed: 2),
        configuration: stage.configuration,
      )
    }
  }
  // @use-case:end conversations.followup.followup-inherits-launch-choices#unit-tests.torn-down-refuses
}
