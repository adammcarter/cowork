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

@Suite("conversations.followup.historical-launch-facts-are-unproven")
struct HistoricalLaunchFactsAreUnprovenTests {
  // @use-case:conversations.followup.historical-launch-facts-are-unproven#unit-tests.old-records-decode-and-refuse-proven-inheritance
  @Test func `old records decode and refuse proven inheritance`() async throws {
    let stage = LaunchChoicesStage()
    var record = Record(
      id: WaitStage.mint(seed: 1),
      backend: "c",
      intent: "old",
      origin: Origin(session: "s"),
      startedAt: Date(),
      continuation: "handle",
      ending: Ending(state: .succeeded, at: Date()),
    )
    let bytes = try JSONEncoder().encode(record)
    record = try JSONDecoder().decode(Record.self, from: bytes)
    #expect(record.launchFacts == nil)
    try await stage.records.create(record)
    await #expect(throws: ConversationFailure.unprovenInheritance) {
      try await stage.records.followUp(
        record.id,
        request: stage.request(seed: 2),
        configuration: stage.configuration,
      )
    }
    let unproven = try await stage.records.followUp(record.id, request: stage.request(seed: 3))
    #expect(!unproven.inheritanceProven)
  }

  // @use-case:end conversations.followup.historical-launch-facts-are-unproven#unit-tests.old-records-decode-and-refuse-proven-inheritance

  // @use-case:conversations.followup.historical-launch-facts-are-unproven#unit-tests.old-requests-decode
  @Test func `old requests decode`() throws {
    let request = LaunchChoicesStage().request()
    var object = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
    for key in [
      "tags",
      "workers",
      "teardown",
      "provisionWorkspace",
      "acknowledgeChangedBackend",
      "inheritedStandingPresence",
      "toolServersSpecified",
      "inheritedWorkspace",
    ] {
      object[key] = nil
    }
    let old = try JSONDecoder().decode(
      LaunchRequest.self,
      from: JSONSerialization.data(withJSONObject: object),
    )
    #expect(old.tags == nil)
    #expect(old.workers == nil)
    #expect(old.provisionWorkspace == nil)
  }

  // @use-case:end conversations.followup.historical-launch-facts-are-unproven#unit-tests.old-requests-decode

  // @use-case:conversations.followup.historical-launch-facts-are-unproven#unit-tests.compatibility-retains-unproven-provenance
  @Test func `compatibility retains unproven provenance`() async throws {
    let stage = LaunchChoicesStage()
    let record = Record(
      id: WaitStage.mint(seed: 1),
      backend: "c",
      intent: "Old",
      origin: Origin(session: "s"),
      startedAt: Date(),
      continuation: "handle",
      ending: Ending(state: .succeeded, at: Date()),
    )
    try await stage.records.create(record)
    let next = try await stage.records.followUp(
      record.id,
      request: stage.request(seed: 2),
      configuration: stage.configuration,
      allowUnproven: true,
    )
    #expect(!next.inheritanceProven)
    #expect(next.request.predecessorInheritanceProven == false)
    let handle = try await stage.launcher.launch(next.request, as: next.row)
    _ = try await handle.settled()
    #expect(await stage.records.read(handle.id)?.predecessorInheritanceProven == false)
  }
  // @use-case:end conversations.followup.historical-launch-facts-are-unproven#unit-tests.compatibility-retains-unproven-provenance
}
