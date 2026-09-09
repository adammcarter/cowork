//: @use-case:conversations.followup.a_credential_is_committed_to_and_never_stored
import CoworkConfig
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.a_credential_is_committed_to_and_never_stored")
struct ACredentialIsCommittedToAndNeverStoredTests {
  @Test func `a rotated value under an unchanged name is a change`() throws {
    let before = try Self.snapshot(resolving: "sk-conspicuous-alpha")
    let after = try Self.snapshot(resolving: "sk-conspicuous-beta")
    #expect(before.digest != after.digest)
    #expect(before.differences(to: after).map(\.field) == ["credential.KEY"])
  }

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

  @Test func `absence is not an empty value`() throws {
    #expect(try Self.snapshot(resolving: nil).digest != Self.snapshot(resolving: "").digest)
  }

  @Test func `one key answers two processes over one root`() {
    let secret = Data(repeating: 7, count: 32)
    let first = KeyedCommitment(key: secret)
    let second = KeyedCommitment(key: secret)
    #expect(first.commitment(to: "v", named: "KEY") == second.commitment(to: "v", named: "KEY"))
    #expect(first.commitment(to: "v", named: "KEY")
      != KeyedCommitment(key: Data(repeating: 8, count: 32)).commitment(to: "v", named: "KEY"))
  }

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

//: @use-case:end conversations.followup.a_credential_is_committed_to_and_never_stored
