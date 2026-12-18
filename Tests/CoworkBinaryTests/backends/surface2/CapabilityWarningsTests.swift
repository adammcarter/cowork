import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("backends.surface2.capability-warnings")
struct CapabilityWarningsTests {
  // @use-case:backends.surface2.capability-warnings#unit-tests.repeated-public-surface
  @Test(.soak) func `repeated public surface`() async throws {
    for _ in 0 ..< 3 {
      let result = try await BinaryIdentityJourney.run("warnings")
      #expect(result.contains("binary-identity warnings: green"), "\(result)")
    }
  }

  // @use-case:end backends.surface2.capability-warnings#unit-tests.repeated-public-surface

  // @use-case:backends.surface2.capability-warnings#unit-tests.public-surface
  @Test func `public surface`() async throws {
    let result = try await BinaryIdentityJourney.run("warnings")
    #expect(result.contains("binary-identity warnings: green"), "\(result)")
  }

  // @use-case:end backends.surface2.capability-warnings#unit-tests.public-surface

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
    let expected: [String]
    do { try SessionSelection.validate(row)
      expected = []
    } catch {
      if case let .invalidChoice(reason) = error {
        expected = [reason]
      } else {
        expected = ["\(error)"]
      }
    }
    #expect(sessionWarnings(row) == expected)
    if driver == "cowork-session-v1" || driver == "acp" {
      #expect(expected.isEmpty)
    }
    if driver == "mcp" {
      #expect(expected == ["interactive.unsupported_driver: mcp"])
    }
    if driver == "resume-per-turn" {
      #expect(expected == ["interactive.resume_unavailable"])
      row.resumeArgs = ["{resume}"]
      row.continuationField = "session_id"
      #expect(sessionWarnings(row).isEmpty)
    }
  }
  // @use-case:end backends.surface2.capability-warnings#unit-tests.admission-predicate
}
