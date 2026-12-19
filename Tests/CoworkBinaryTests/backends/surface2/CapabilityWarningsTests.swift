import CoworkConfig
import CoworkFailures
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("backends.surface2.capability-warnings")
struct CapabilityWarningsTests {
  // @use-case:backends.surface2.capability-warnings#unit-tests.admission-predicate
  @Test(arguments: [
    "retained-stdin",
    "resume-per-turn",
    "cowork-session-v1",
    "acp",
    "mcp",
    "unknown-format",
  ])
  func `admission predicate`(_ driver: String) {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [], driver: driver)
    let expected: [FailureWord]
    do { try SessionSelection.validate(row)
      expected = []
    } catch {
      expected = [error.word]
    }
    #expect(sessionWarnings(row).map(\.word) == expected)
    if driver == "cowork-session-v1" || driver == "acp" {
      #expect(expected.isEmpty)
    }
    if driver == "mcp" {
      #expect(expected.map(\.text) == ["interactive.unsupported_driver"])
    }
    if driver == "resume-per-turn" {
      #expect(expected.map(\.text) == ["interactive.resume_unavailable"])
      row.resumeArgs = ["{resume}"]
      row.continuationField = "session_id"
      #expect(sessionWarnings(row).isEmpty)
    }
  }

  // @use-case:end backends.surface2.capability-warnings#unit-tests.admission-predicate

  // @use-case:backends.surface2.capability-warnings#unit-tests.the-driver-rides-beside-the-word
  @Test(arguments: ["mcp", "unknown-format"])
  func `a warning names its driver in a field of its own, never in the word`(_ driver: String) {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [], driver: driver)

    let warnings = sessionWarnings(row)

    #expect(warnings.map(\.driver) == [driver])
    #expect(warnings.allSatisfy { !$0.word.text.contains(driver) })
  }
  // @use-case:end backends.surface2.capability-warnings#unit-tests.the-driver-rides-beside-the-word
}
