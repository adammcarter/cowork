import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.parity.unwired-standing-is-refused")
struct UnwiredStandingIsRefusedTests {
  // @use-case:workers.parity.unwired-standing-is-refused#unit-tests.unwired-standing-refuses-before-side-effects
  @Test(arguments: 0 ..< 4, ["", "required policy"])
  func `unwired standing refuses before side effects`(
    variant: Int,
    text: String,
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = variant == 0 ? nil : (variant == 3 ? "" : "{workspace}/standing")
    row.standingArgs = variant == 1 ? nil : (variant == 2 ? [] : ["--standing", "{standing_file}"])
    let stage = LaunchStage(row: row)
    do {
      _ = try await stage.launch(stage.request(standingText: text))
      Issue.record("required standing was silently discarded")
    } catch { #expect(String(describing: error).lowercased().contains("standing")) }
    #expect(await stage.records.list().isEmpty)
    #expect(await stage.spawner.specs.isEmpty)
  }

  // @use-case:end workers.parity.unwired-standing-is-refused#unit-tests.unwired-standing-refuses-before-side-effects

  // @use-case:workers.parity.unwired-standing-is-refused#unit-tests.carrier-creation-is-recorded-only-after-a-successful-write
  @Test(arguments: [true, false])
  func `carrier creation is recorded only after a successful write`(refuse: Bool) async throws {
    var row = LaunchStage.minimalRow()
    row.standingFile = "{workspace}/standing"
    row.standingArgs = ["--standing", "{standing_file}"]
    let stage = LaunchStage(row: row)
    let carrier = stage.files.standingDirectory(for: stage.id) + "/standing"
    if refuse {
      stage.files.refusing = [carrier]
    }
    do {
      _ = try await stage.launch(stage.request(standingText: "policy")).settled()
      #expect(!refuse)
    } catch { #expect(refuse) }
    let record = try #require(await stage.records.read(stage.id))
    #expect(record.launchFacts?.standingPresent == true)
    #expect(record.completion?.notes.contains("standing carrier created") == !refuse)
    #expect(stage.files.written(for: stage.id).isEmpty == refuse)
  }
  // @use-case:end workers.parity.unwired-standing-is-refused#unit-tests.carrier-creation-is-recorded-only-after-a-successful-write
}
