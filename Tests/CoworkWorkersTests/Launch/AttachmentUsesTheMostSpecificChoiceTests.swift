//: @use-case:workers.launch.attachment_uses_the_most_specific_choice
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

@Suite("workers.launch.attachment_uses_the_most_specific_choice")
struct AttachmentUsesTheMostSpecificChoiceTests {
  @Test(arguments: [CoworkConfig.Attachment.attached, .detached])
  func precedence(explicit: CoworkConfig.Attachment) async throws {
    var row = LaunchChoicesStage.row()
    row.attachment = .detached
    let stage = LaunchChoicesStage(row: row)
    let handle = try await stage.launch(workers: explicit)
    _ = try await handle.settled()
    #expect(await stage.records.read(handle.id)?.launchFacts?.workers == explicit.rawValue)
  }

  @Test func `row and general defaults`() async throws {
    var row = LaunchChoicesStage.row()
    row.attachment = .detached
    for stage in [LaunchChoicesStage(row: row), LaunchChoicesStage(general: .detached)] {
      let handle = try await stage.launch()
      _ = try await handle.settled()
      #expect(await stage.records.read(handle.id)?.launchFacts?.workers == "detached")
    }
  }

  @Test func `detached conversation refuses`() async throws {
    let stage = LaunchChoicesStage()
    await #expect(throws: LaunchRefusal.self) {
      try await stage.launch(workers: .detached, conversation: .streamJSON)
    }
    #expect(await stage.spawner.specs.isEmpty)
  }
}

//: @use-case:end workers.launch.attachment_uses_the_most_specific_choice
