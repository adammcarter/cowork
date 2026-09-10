//: @use-case:workers.launch.the_denial_rule_precedes_every_workers_prose
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker that is refused a permission and quietly works around it hands the
/// caller work nobody sanctioned. Cowork says so itself, on every dispatch, in
/// front of whatever the caller had to say.
@Suite("workers.launch.the_denial_rule_precedes_every_workers_prose")
struct TheDenialRulePrecedesEveryWorkersProseTests {
  @Test func `the carrier opens with the rule and then the callers prose`() async throws {
    let stage = LaunchStage(row: Self.carrierRow(), script: .init(lingers: .seconds(5)))
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    let handle = try await stage.launch(stage.request(standingText: "# Standing\nBe brief."))
    #expect(stage.files.written(for: stage.id)[carrier] == """
    If a permission or approval is denied, report it with tell_parent and stop; \
    never work around it.

    # Standing
    Be brief.
    """)
    await handle.cancel()
  }

  @Test func `a row with standing args gets a carrier even with no caller prose`() async throws {
    let stage = LaunchStage(row: Self.carrierRow())
    let carrier = stage.files.standingDirectory(for: stage.id) + "/s.md"
    _ = try await stage.launch().settled()
    #expect(stage.files.written(for: stage.id)[carrier] == DenialRule.text)
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments.contains(carrier))
  }

  @Test func `a row with no standing args has the rule prepended to its task`() async throws {
    let stage = LaunchStage(row: LaunchStage.minimalRow())
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments == ["-p", DenialRule.text + "\n\nDo the thing"])
    #expect(stage.files.written(for: stage.id).isEmpty)
  }

  @Test func `the record keeps the callers brief, not the copy the worker was handed`(
  ) async throws {
    let stage = LaunchStage(row: LaunchStage.minimalRow())
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()
    let record = await stage.records.read(stage.id)
    #expect(record?.task == "Do the thing")
  }

  @Test func `a stdin row gets the rule in front of the task it is fed`() async throws {
    var row = LaunchStage.minimalRow()
    row.args = []
    row.taskDelivery = .stdinRaw
    let stage = LaunchStage(row: row)
    _ = try await stage.launch(stage.request(task: "Do the thing")).settled()
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.stdin == Data((DenialRule.text + "\n\nDo the thing").utf8))
  }

  @Test(arguments: [
    (true, StandingRule.carrier),
    (false, StandingRule.task),
  ])
  func `the record says which route the rule took`(
    _ carries: Bool, _ expected: StandingRule,
  ) async throws {
    let stage = LaunchStage(row: carries ? Self.carrierRow() : LaunchStage.minimalRow())
    _ = try await stage.launch().settled()
    let record = await stage.records.read(stage.id)
    #expect(record?.launchFacts?.standingRule == expected.rawValue)
  }
}

// MARK: - Helpers

private extension TheDenialRulePrecedesEveryWorkersProseTests {
  static func carrierRow() -> CLI {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/s.md"
    row.standingArgs = ["--system", "{standing_file}"]
    return row
  }
}

//: @use-case:end workers.launch.the_denial_rule_precedes_every_workers_prose
