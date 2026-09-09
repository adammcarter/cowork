//: @use-case:config.loading.retention_ttl_is_nonnegative
import Testing
@testable import CoworkConfig

@Suite("config.loading.retention_ttl_is_nonnegative")
struct RetentionTtlIsNonnegativeTests {
  @Test(arguments: [0, 1, Int.max])
  func `schema and loader preserve nonnegative TTL`(_ seconds: Int) throws {
    let outcome = V1Loader().load([
      "schema": .integer(1),
      "retention": .table(["ttl_seconds": .integer(seconds)]),
    ])
    let loaded = try #require(outcome.configuration)
    #expect(loaded.retention.ttlSeconds == seconds)
  }

  @Test(arguments: [-1, Int.min])
  func `negative TTL refuses by name`(_ seconds: Int) {
    let outcome = V1Loader().load([
      "schema": .integer(1),
      "retention": .table(["ttl_seconds": .integer(seconds)]),
    ])
    #expect(outcome.refusals.contains { $0.path == "retention.ttl_seconds" })
  }

  @Test func `omission remains optional`() throws {
    let loaded = try #require(V1Loader().load(["schema": .integer(1)]).configuration)
    #expect(loaded.retention.ttlSeconds == nil)
  }
}

//: @use-case:end config.loading.retention_ttl_is_nonnegative
