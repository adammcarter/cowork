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

@Suite("workers.launch.attachment-uses-the-most-specific-choice")
struct AttachmentUsesTheMostSpecificChoiceTests {
  // @use-case:workers.launch.attachment-uses-the-most-specific-choice#unit-tests.precedence
  @Test(arguments: [CoworkConfig.Attachment.attached, .detached])
  func precedence(explicit: CoworkConfig.Attachment) async throws {
    var row = LaunchChoicesStage.row()
    row.attachment = .detached
    let stage = LaunchChoicesStage(row: row)
    let handle = try await stage.launch(workers: explicit)
    _ = try await handle.settled()
    #expect(await stage.records.read(handle.id)?.launchFacts?.workers == explicit.rawValue)
  }

  // @use-case:end workers.launch.attachment-uses-the-most-specific-choice#unit-tests.precedence

  // @use-case:workers.launch.attachment-uses-the-most-specific-choice#unit-tests.row-and-general-defaults
  @Test func `row and general defaults`() async throws {
    var row = LaunchChoicesStage.row()
    row.attachment = .detached
    for stage in [LaunchChoicesStage(row: row), LaunchChoicesStage(general: .detached)] {
      let handle = try await stage.launch()
      _ = try await handle.settled()
      #expect(await stage.records.read(handle.id)?.launchFacts?.workers == "detached")
    }
  }

  // @use-case:end workers.launch.attachment-uses-the-most-specific-choice#unit-tests.row-and-general-defaults

  // @use-case:workers.launch.attachment-uses-the-most-specific-choice#unit-tests.detached-conversation-refuses
  @Test func `detached conversation refuses`() async throws {
    let stage = LaunchChoicesStage()
    await #expect(throws: LaunchRefusal.self) {
      try await stage.launch(workers: .detached, conversation: .streamJSON)
    }
    #expect(await stage.spawner.specs.isEmpty)
  }
  // @use-case:end workers.launch.attachment-uses-the-most-specific-choice#unit-tests.detached-conversation-refuses
}
