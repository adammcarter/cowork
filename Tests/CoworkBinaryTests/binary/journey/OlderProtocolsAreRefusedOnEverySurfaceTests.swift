import Testing
import TestSupport

@Suite("binary.journey.older-protocols-are-refused-on-every-surface")
struct OlderProtocolsAreRefusedOnEverySurfaceTests {
  // @use-case:binary.journey.older-protocols-are-refused-on-every-surface#unit-tests.every-surface
  @Test(arguments: ["stdio", "connect", "worker"])
  func `the real executable refuses an older revision and goes on answering 2026-07-28`(
    surface: String,
  ) async throws {
    let result = try await SurfaceVersionsJourney.run(surface)

    #expect(result.contains("versions \(surface): green"), "\(result)")
  }
  // @use-case:end binary.journey.older-protocols-are-refused-on-every-surface#unit-tests.every-surface
}
