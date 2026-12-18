import Testing
import TestSupport

@Suite("tools.surface2.serving-directives")
struct ServingDirectivesTests {
  // @use-case:tools.surface2.serving-directives#unit-tests.repeated-public-surface
  @Test(.soak) func `repeated public surface`() async throws {
    for _ in 0 ..< 3 {
      let result = try await BinaryIdentityJourney.run("directives")
      #expect(result.contains("binary-identity directives: green"), "\(result)")
    }
  }

  // @use-case:end tools.surface2.serving-directives#unit-tests.repeated-public-surface

  // @use-case:tools.surface2.serving-directives#unit-tests.public-surface
  @Test func `public surface`() async throws {
    let result = try await BinaryIdentityJourney.run("directives")
    #expect(result.contains("binary-identity directives: green"), "\(result)")
  }
  // @use-case:end tools.surface2.serving-directives#unit-tests.public-surface
}
