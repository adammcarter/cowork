//: @use-case:tools.surface2.serving_directives
import Testing
import TestSupport

@Suite("tools.surface2.serving_directives")
struct ServingDirectivesTests {
  @Test(.soak) func `repeated public surface`() async throws {
    for _ in 0 ..< 3 {
      let result = try await SurfaceJourney.run("directives")
      #expect(result.contains("surface2 directives: green"), "\(result)")
    }
  }

  @Test func `public surface`() async throws {
    let result = try await SurfaceJourney.run("directives")
    #expect(result.contains("surface2 directives: green"), "\(result)")
  }
}

//: @use-case:end tools.surface2.serving_directives
