//: @use-case:tools.surface2.serving_directives
import Testing
import TestSupport

@Suite("tools.surface2.serving_directives")
struct ServingDirectivesTests {
  @Test(.soak) func `repeated public surface`() async throws {
    for _ in 0 ..< 3 {
      let result = try await BinaryIdentityJourney.run("directives")
      #expect(result.contains("binary-identity directives: green"), "\(result)")
    }
  }

  @Test func `public surface`() async throws {
    let result = try await BinaryIdentityJourney.run("directives")
    #expect(result.contains("binary-identity directives: green"), "\(result)")
  }
}

//: @use-case:end tools.surface2.serving_directives
