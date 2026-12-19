import CoworkConfig
import CoworkContract
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.standing.a-row-reports-whether-standing-is-wired")
struct ARowReportsWhetherStandingIsWiredTests {
  // @use-case:backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.a-row-with-no-cowork-operated-mechanism-reports-false-by-name
  @Test(arguments: ["neither", "file-only", "args-only", "empty-file", "bad-template"])
  func `a row with no cowork-operated mechanism reports false, by name`(
    named: String,
  ) async throws {
    let row = try #require(await listing().first { $0.id == named })
    #expect(row.standing == false)
    #expect(row.standingReason == StandingWiring.notWired)
  }

  // @use-case:end backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.a-row-with-no-cowork-operated-mechanism-reports-false-by-name

  // @use-case:backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.the-wired-row-reports-true-and-says-cowork-never-watched-it-load
  @Test func `the wired row reports true, and says cowork never watched it load`() async throws {
    let row = try #require(await listing().first { $0.id == "wired" })
    #expect(row.standing == true)
    #expect(row.standingReason == StandingWiring.unverified)
  }

  // @use-case:end backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.the-wired-row-reports-true-and-says-cowork-never-watched-it-load

  // @use-case:backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.the-listing-and-the-launch-refusal-agree-row-for-row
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

  // @use-case:end backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.the-listing-and-the-launch-refusal-agree-row-for-row

  // @use-case:backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.an-endpoint-has-no-standing-mechanism-to-report-and-says-nothing-about-one
  @Test func `an endpoint has no standing mechanism to report, and says nothing about one`()
    async throws
  {
    let row = try #require(await listing().first { $0.id == "p" })
    #expect(row.standing == nil)
    #expect(row.standingReason == nil)
  }
  // @use-case:end backends.standing.a-row-reports-whether-standing-is-wired#unit-tests.an-endpoint-has-no-standing-mechanism-to-report-and-says-nothing-about-one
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
