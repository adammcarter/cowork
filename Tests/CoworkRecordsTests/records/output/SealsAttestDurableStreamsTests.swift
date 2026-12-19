import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.seals-attest-durable-streams")
struct SealsAttestDurableStreamsTests {
  // @use-case:records.output.seals-attest-durable-streams#unit-tests.persisted-attestation
  @Test func `persisted attestation`() async throws {
    let root = try TemporaryRoot()
    let record = RecordStage.record(RecordStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let output: any OutputStoring = FileOutputStore(root: root.url)
    try await output.append(Data("safe".utf8), to: .stdout, of: record.id)
    try await output.recordRedactions(3, for: .stdout, of: record.id)
    #expect(try await output.read(.stdout, of: record.id).flushed == false)
    try await output.seal(record.id)
    let fresh: any OutputStoring = FileOutputStore(root: root.url)
    let stdout = try await fresh.read(.stdout, of: record.id)
    let stderr = try await fresh.read(.stderr, of: record.id)
    #expect(stdout.redactions == 3)
    #expect(stderr.redactions == 0)
    #expect(stdout.flushed)
    #expect(stderr.flushed)
    #expect(stdout.generation != nil)
    #expect(stdout.generation == stderr.generation)
  }

  // @use-case:end records.output.seals-attest-durable-streams#unit-tests.persisted-attestation

  // @use-case:records.output.seals-attest-durable-streams#unit-tests.failed-flush-does-not-publish-seal
  @Test func `failed flush does not publish seal`() async throws {
    let root = try TemporaryRoot()
    let record = RecordStage.record(RecordStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let output: any OutputStoring = FileOutputStore(root: root.url)
    try await output.append(Data("safe".utf8), to: .stdout, of: record.id)
    let stderr = root.url.appending(path: "dispatches/\(record.id.value)/stderr.log")
    try FileManager.default.createDirectory(at: stderr, withIntermediateDirectories: false)
    await #expect(throws: OutputStoreFailure.self) { try await output.seal(record.id) }
    let remaining = try await output.read(.stdout, of: record.id)
    #expect(!remaining.sealed)
    #expect(!remaining.flushed)
    #expect(remaining.generation == nil)
    try FileManager.default.removeItem(at: stderr)
    try await output.seal(record.id)
    #expect(try await output.read(.stdout, of: record.id).flushed)
  }

  // @use-case:end records.output.seals-attest-durable-streams#unit-tests.failed-flush-does-not-publish-seal

  // @use-case:records.output.seals-attest-durable-streams#unit-tests.historical-ledger-and-invalid-count
  @Test func `historical ledger and invalid count`() async throws {
    let root = try TemporaryRoot()
    let record = RecordStage.record(RecordStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let output: any OutputStoring = FileOutputStore(root: root.url)
    try await output.create(record.id)
    await #expect(throws: OutputStoreFailure.self) {
      try await output.recordRedactions(-1, for: .stdout, of: record.id)
    }
    let ledger = root.url.appending(path: "dispatches/\(record.id.value)/output.json")
    try Data(#"{"dropped":{},"sealedAt":12345,"sealedBytes":0}"#.utf8).write(to: ledger)
    let old = try await output.read(.stderr, of: record.id)
    #expect(old.sealed)
    #expect(!old.flushed)
    #expect(old.generation == nil)
  }
  // @use-case:end records.output.seals-attest-durable-streams#unit-tests.historical-ledger-and-invalid-count
}
