//: @use-case:workers.launch.launch_facts_are_frozen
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

@Suite("workers.launch.launch_facts_are_frozen")
struct LaunchFactsAreFrozenTests {
  @Test func `round trip`() async throws {
    let stage = LaunchChoicesStage()
    let request = stage.request(
      model: "m",
      effort: "deep",
      workspace: "/given",
      standing: "private prose",
    )
    let handle = try await stage.launcher.launch(request, as: "c")
    _ = try await handle.settled()
    let record = try #require(await stage.records.read(handle.id))
    let facts = try #require(record.launchFacts)
    #expect(facts.model == "m")
    #expect(facts.effort == "deep")
    #expect(facts.workspace == "/given")
    #expect(facts.standingPresent)
    #expect(!facts.backendFingerprint.isEmpty)
    let data = try JSONEncoder().encode(record)
    #expect(!String(decoding: data, as: UTF8.self).contains("private prose"))
    #expect(try JSONDecoder().decode(Record.self, from: data).launchFacts == facts)
  }

  @Test func `proven absences`() async throws {
    let stage = LaunchChoicesStage()
    let handle = try await stage.launch()
    _ = try await handle.settled()
    let facts = try #require(await stage.records.read(handle.id)?.launchFacts)
    #expect(facts.model == nil)
    #expect(facts.toolServers.isEmpty)
    #expect(!facts.standingPresent)
  }
}

//: @use-case:end workers.launch.launch_facts_are_frozen
