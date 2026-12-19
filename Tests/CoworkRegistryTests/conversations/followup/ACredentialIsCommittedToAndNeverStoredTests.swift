import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.a-credential-is-committed-to-and-never-stored")
struct ACredentialIsCommittedToAndNeverStoredTests {
  // @use-case:conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.a-rotated-value-under-an-unchanged-name-is-a-change
  @Test func `a rotated value under an unchanged name is a change`() throws {
    let before = try Self.snapshot(resolving: "sk-conspicuous-alpha")
    let after = try Self.snapshot(resolving: "sk-conspicuous-beta")
    #expect(before.digest != after.digest)
    #expect(before.differences(to: after).map(\.field) == ["credential.KEY"])
  }

  // @use-case:end conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.a-rotated-value-under-an-unchanged-name-is-a-change

  // @use-case:conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.the-value-is-nowhere-in-what-was-written-down
  @Test func `the value is nowhere in what was written down`() throws {
    let snapshot = try Self.snapshot(resolving: "sk-conspicuous-alpha")
    let stored = try String(decoding: JSONEncoder().encode(snapshot), as: UTF8.self)
    #expect(!stored.contains("sk-conspicuous-alpha"))
    #expect(!snapshot.digest.contains("sk-conspicuous-alpha"))
    let moved = try snapshot.differences(to: Self.snapshot(resolving: "sk-conspicuous-beta"))
    let rendered = moved.map(\.description).joined(separator: "\n")
    #expect(rendered.contains("KEY"))
    #expect(!rendered.contains("sk-conspicuous-alpha"))
    #expect(!rendered.contains("sk-conspicuous-beta"))
  }

  // @use-case:end conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.the-value-is-nowhere-in-what-was-written-down

  // @use-case:conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.absence-is-not-an-empty-value
  @Test func `absence is not an empty value`() throws {
    #expect(try Self.snapshot(resolving: nil).digest != Self.snapshot(resolving: "").digest)
  }

  // @use-case:end conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.absence-is-not-an-empty-value

  // @use-case:conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.one-key-answers-two-processes-over-one-root
  @Test func `one key answers two processes over one root`() {
    let secret = Data(repeating: 7, count: 32)
    let first = KeyedCommitment(key: secret)
    let second = KeyedCommitment(key: secret)
    #expect(first.commitment(to: "v", named: "KEY") == second.commitment(to: "v", named: "KEY"))
    #expect(first.commitment(to: "v", named: "KEY")
      != KeyedCommitment(key: Data(repeating: 8, count: 32)).commitment(to: "v", named: "KEY"))
  }

  // @use-case:end conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.one-key-answers-two-processes-over-one-root

  // @use-case:conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.a-value-moved-between-names-is-a-change
  @Test func `a value moved between names is a change`() throws {
    var first = LaunchChoicesStage.row()
    first.environment = ["A": "shared"]
    var second = LaunchChoicesStage.row()
    second.environment = ["B": "shared"]
    let service = backendFingerprinter(committing: KeyedCommitment(key: Data(
      repeating: 7,
      count: 32,
    )))
    let before = try service.snapshot("c", in: LaunchChoicesStage(row: first).configuration)
    let after = try service.snapshot("c", in: LaunchChoicesStage(row: second).configuration)
    #expect(before.digest != after.digest)
    #expect(before.differences(to: after).map(\.field).sorted() == ["env.A", "env.B"])
  }
  // @use-case:end conversations.followup.a-credential-is-committed-to-and-never-stored#unit-tests.a-value-moved-between-names-is-a-change
}

private extension ACredentialIsCommittedToAndNeverStoredTests {
  static func snapshot(resolving value: String?) throws -> BackendSnapshot {
    var row = LaunchChoicesStage.row()
    row.credential = CredentialReference(variable: "KEY")
    let service = backendFingerprinter(
      resolving: EnvironmentCredentials(value.map { ["KEY": $0] } ?? [:]),
      committing: KeyedCommitment(key: Data(repeating: 7, count: 32)),
    )
    return try service.snapshot("c", in: LaunchChoicesStage(row: row).configuration)
  }
}
