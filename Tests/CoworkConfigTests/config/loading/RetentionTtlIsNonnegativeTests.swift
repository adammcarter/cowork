import Testing
@testable import CoworkConfig

@Suite("config.loading.retention-ttl-is-nonnegative")
struct RetentionTtlIsNonnegativeTests {
  // @use-case:config.loading.retention-ttl-is-nonnegative#unit-tests.schema-and-loader-preserve-nonnegative-ttl
  @Test(arguments: [0, 1, Int.max])
  func `schema and loader preserve nonnegative TTL`(_ seconds: Int) throws {
    let outcome = V1Loader().load([
      "schema": .integer(1),
      "retention": .table(["ttl_seconds": .integer(seconds)]),
    ])
    let loaded = try #require(outcome.configuration)
    #expect(loaded.retention.ttlSeconds == seconds)
  }

  // @use-case:end config.loading.retention-ttl-is-nonnegative#unit-tests.schema-and-loader-preserve-nonnegative-ttl

  // @use-case:config.loading.retention-ttl-is-nonnegative#unit-tests.negative-ttl-refuses-by-name
  @Test(arguments: [-1, Int.min])
  func `negative TTL refuses by name`(_ seconds: Int) {
    let outcome = V1Loader().load([
      "schema": .integer(1),
      "retention": .table(["ttl_seconds": .integer(seconds)]),
    ])
    #expect(outcome.refusals.contains { $0.path == "retention.ttl_seconds" })
  }

  // @use-case:end config.loading.retention-ttl-is-nonnegative#unit-tests.negative-ttl-refuses-by-name

  // @use-case:config.loading.retention-ttl-is-nonnegative#unit-tests.omission-remains-optional
  @Test func `omission remains optional`() throws {
    let loaded = try #require(V1Loader().load(["schema": .integer(1)]).configuration)
    #expect(loaded.retention.ttlSeconds == nil)
  }
  // @use-case:end config.loading.retention-ttl-is-nonnegative#unit-tests.omission-remains-optional
}
