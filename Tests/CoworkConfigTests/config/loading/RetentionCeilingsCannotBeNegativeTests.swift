import Testing
@testable import CoworkConfig

@Suite("config.loading.retention-ceilings-cannot-be-negative")
struct RetentionCeilingsCannotBeNegativeTests {
  // @use-case:config.loading.retention-ceilings-cannot-be-negative#unit-tests.every-negative-retention-ceiling-refuses-by-path
  @Test(arguments: keys, [
    -1,
    Int.min,
  ])
  func `every negative retention ceiling refuses by path`(key: String, value: Int) {
    let outcome = V1Loader().load(document([key: .integer(value)]))
    #expect(outcome.refusals.count == 1)
    #expect(outcome.refusals.first?.path == "retention.\(key)")
    #expect(outcome.refusals.first?.message.contains(String(value)) == true)
  }

  // @use-case:end config.loading.retention-ceilings-cannot-be-negative#unit-tests.every-negative-retention-ceiling-refuses-by-path

  // @use-case:config.loading.retention-ceilings-cannot-be-negative#unit-tests.nonnegative-ceilings-and-omitted-ceilings-load
  @Test(arguments: [
    0,
    1,
    Int.max,
  ])
  func `nonnegative ceilings and omitted ceilings load`(value: Int) {
    let entries = Dictionary(uniqueKeysWithValues: Self.keys.filter { !$0.contains("mirror") }
      .map { ($0, ConfigValue.integer(value)) })
    #expect(V1Loader().load(document(entries)).refusals.isEmpty)
    #expect(V1Loader().load(document([:])).refusals.isEmpty)
  }

  // @use-case:end config.loading.retention-ceilings-cannot-be-negative#unit-tests.nonnegative-ceilings-and-omitted-ceilings-load

  // @use-case:config.loading.retention-ceilings-cannot-be-negative#unit-tests.mirror-stores-are-unsupported
  @Test(arguments: ["live_mirror_bytes_per_source", "live_mirror_bytes_total"], [0, 1, Int.max])
  func `mirror stores are unsupported`(key: String, value: Int) {
    let outcome = V1Loader().load(document([key: .integer(value)]))
    #expect(outcome.refusals == [.unsupported(at: "retention.\(key)")])
  }

  // @use-case:end config.loading.retention-ceilings-cannot-be-negative#unit-tests.mirror-stores-are-unsupported

  // @use-case:config.loading.retention-ceilings-cannot-be-negative#unit-tests.all-negative-retention-keys-are-reported-together
  @Test func `all negative retention keys are reported together`() {
    let entries = Dictionary(uniqueKeysWithValues: Self.keys.map { ($0, ConfigValue.integer(-1)) })
    let outcome = V1Loader().load(document(entries))
    #expect(outcome.refusals.map(\.path).sorted() == Self.keys.map { "retention.\($0)" }.sorted())
  }
  // @use-case:end config.loading.retention-ceilings-cannot-be-negative#unit-tests.all-negative-retention-keys-are-reported-together
}

private extension RetentionCeilingsCannotBeNegativeTests {
  static let keys = [
    "live_bytes_per_source",
    "live_bytes_total",
    "live_mirror_bytes_per_source",
    "live_mirror_bytes_total",
    "sealed_bytes_total",
  ]

  func document(_ entries: [String: ConfigValue]) -> [String: ConfigValue] {
    [
      "schema": .integer(1),
      "retention": .table(entries),
    ]
  }
}
