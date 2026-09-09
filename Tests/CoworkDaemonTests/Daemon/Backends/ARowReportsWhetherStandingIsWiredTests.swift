import CoworkConfig
import CoworkWorkers
import Foundation
import Testing
import TestSupport

//: @use-case:backends.standing.a_row_reports_whether_standing_is_wired
@testable import CoworkDaemon

@Suite("backends.standing.a_row_reports_whether_standing_is_wired")
struct ARowReportsWhetherStandingIsWiredTests {
  @Test(arguments: ["neither", "file-only", "args-only", "empty-file", "bad-template"])
  func `a row with no cowork-operated mechanism reports false, by name`(
    named: String,
  ) async throws {
    let row = try #require(await listing().first { $0.id == named })
    #expect(row.standing == false)
    #expect(row.standingReason == StandingWiring.notWired)
  }

  @Test func `the wired row reports true, and says cowork never watched it load`() async throws {
    let row = try #require(await listing().first { $0.id == "wired" })
    #expect(row.standing == true)
    #expect(row.standingReason == StandingWiring.unverified)
  }

  @Test(arguments: ["neither", "file-only", "args-only", "empty-file", "bad-template", "wired"])
  func `the listing and the launch refusal agree, row for row`(named: String) async throws {
    let row = try #require(await listing().first { $0.id == named })
    let stage = try LaunchStage(row: #require(Self.rows()[named]))
    var refused = false
    do {
      _ = try await stage.launch(stage.request(standingText: "policy"))
    } catch {
      refused = true
    }
    #expect(refused == (row.standing == false))
  }

  @Test func `an endpoint has no standing mechanism to report, and says nothing about one`()
    async throws
  {
    let row = try #require(await listing().first { $0.id == "p" })
    #expect(row.standing == nil)
    #expect(row.standingReason == nil)
  }
}

private extension ARowReportsWhetherStandingIsWiredTests {
  /// One row per way of getting standing wrong, and one that is right.
  static func rows() -> [String: CLI] {
    var neither = LaunchStage.minimalRow()
    neither.standingFile = nil
    neither.standingArgs = nil
    var fileOnly = LaunchStage.minimalRow()
    fileOnly.standingFile = "/standing"
    var argsOnly = LaunchStage.minimalRow()
    argsOnly.standingArgs = ["--standing", "{standing_file}"]
    var emptyFile = LaunchStage.minimalRow()
    emptyFile.standingFile = ""
    emptyFile.standingArgs = ["--standing", "{standing_file}"]
    // Decision 12: the carrier is named by a `{workspace}/` template; a bare
    // path is what the launcher refuses as not-a-template.
    var badTemplate = LaunchStage.minimalRow()
    badTemplate.standingFile = "/standing"
    badTemplate.standingArgs = ["--standing", "{standing_file}"]
    var wired = LaunchStage.minimalRow()
    wired.standingFile = "{workspace}/standing"
    wired.standingArgs = ["--standing", "{standing_file}"]
    return [
      "neither": neither, "file-only": fileOnly, "args-only": argsOnly,
      "empty-file": emptyFile, "bad-template": badTemplate, "wired": wired,
    ]
  }

  func listing() async throws -> [BackendDescription] {
    let rig = try await BackendListingRig.open(configuration: Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: ["p": BackendFixtures.endpoint(host: "one.invalid")],
      clis: Self.rows(),
    ))
    let rows = try await rig.list().rows
    await rig.close()
    return rows
  }
}

//: @use-case:end backends.standing.a_row_reports_whether_standing_is_wired
