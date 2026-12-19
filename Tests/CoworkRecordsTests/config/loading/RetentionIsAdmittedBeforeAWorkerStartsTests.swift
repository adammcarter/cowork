import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("config.loading.retention-is-admitted-before-a-worker-starts")
struct RetentionIsAdmittedBeforeAWorkerStartsTests {
  // @use-case:config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-ring-larger-than-the-commitment-is-refused-at-load-by-name
  @Test func `a ring larger than the commitment is refused at load by name`() throws {
    #expect(throws: OutputCeilingFailure.exceedsCommitment(
      name: "liveBytesPerSource",
      value: 4096,
      commitment: "liveBytesTotal",
      allowed: 1024,
    )) {
      _ = try OutputCeilings(liveBytesPerSource: 4096, liveBytesTotal: 1024)
    }
    #expect(throws: Never.self) {
      _ = try OutputCeilings(liveBytesPerSource: 1024, liveBytesTotal: 1024)
    }
  }

  // @use-case:end config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-ring-larger-than-the-commitment-is-refused-at-load-by-name

  // @use-case:config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-dispatch-the-commitment-cannot-hold-is-refused-before-its-worker
  @Test func `a dispatch the commitment cannot hold is refused before its worker`() async throws {
    let stage = try Stage(perSource: 8, total: 16)
    let first = try await stage.record(seed: 1)
    try await stage.output.create(first)
    let second = try await stage.record(seed: 2)
    await #expect(throws: OutputStoreFailure.self) { try await stage.output.create(second) }
    #expect(!FileManager.default.fileExists(
      atPath: stage.root.url.appending(path: "dispatches/\(second.value)/output.json").path,
    ), "nothing was claimed for a dispatch that was refused")
  }

  // @use-case:end config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-dispatch-the-commitment-cannot-hold-is-refused-before-its-worker

  // @use-case:config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.the-refusal-names-retention
  @Test func `the refusal names retention`() async throws {
    let stage = try Stage(perSource: 8, total: 16)
    try await stage.output.create(stage.record(seed: 1))
    let second = try await stage.record(seed: 2)
    do {
      try await stage.output.create(second)
      Issue.record("the second dispatch was admitted")
    } catch {
      guard case let .retentionRefused(id, reason) = error else {
        Issue.record("refused as \(error), not by retention")
        return
      }
      #expect(id == second)
      #expect(reason.contains("retention"))
    }
  }

  // @use-case:end config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.the-refusal-names-retention

  // @use-case:config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.an-admitted-dispatch-keeps-the-ring-it-was-admitted-for
  @Test func `an admitted dispatch keeps the ring it was admitted for`() async throws {
    let stage = try Stage(perSource: 8, total: 16)
    let id = try await stage.record(seed: 1)
    try await stage.output.create(id)
    try await stage.output.append(Data(repeating: 65, count: 32), to: .stdout, of: id)
    let capture = try await stage.output.read(.stdout, of: id)
    #expect(capture.bytes.count == 8, "the ring is the one the dispatch was admitted for")
    #expect(capture.droppedBytes == 24)
  }

  // @use-case:end config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.an-admitted-dispatch-keeps-the-ring-it-was-admitted-for

  // @use-case:config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-sealed-dispatch-stops-spending-the-commitment
  @Test func `a sealed dispatch stops spending the commitment`() async throws {
    let stage = try Stage(perSource: 8, total: 16)
    let first = try await stage.record(seed: 1)
    try await stage.output.create(first)
    try await stage.output.seal(first)
    let second = try await stage.record(seed: 2)
    try await stage.output.create(second)
    #expect(try await stage.output.read(.stdout, of: second).bytes.isEmpty)
  }

  // @use-case:end config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-sealed-dispatch-stops-spending-the-commitment

  // @use-case:config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-configuration-with-no-commitment-admits-every-dispatch
  @Test func `a configuration with no commitment admits every dispatch`() async throws {
    let stage = try Stage(perSource: 8, total: nil)
    for seed in 1 ... 8 {
      try await stage.output.create(stage.record(seed: UInt64(seed)))
    }
  }
  // @use-case:end config.loading.retention-is-admitted-before-a-worker-starts#unit-tests.a-configuration-with-no-commitment-admits-every-dispatch
}

private extension RetentionIsAdmittedBeforeAWorkerStartsTests {
  struct Stage {
    let root: TemporaryRoot
    let records: FileRecordStore
    let output: FileOutputStore

    init(perSource: Int?, total: Int?) throws {
      root = try TemporaryRoot()
      records = FileRecordStore(root: root.url)
      output = try FileOutputStore(
        root: root.url,
        ceilings: OutputCeilings(liveBytesPerSource: perSource, liveBytesTotal: total),
      )
    }

    func record(seed: UInt64) async throws -> DispatchID {
      let id = RecordStage.mint(seed: seed)
      try await records.create(RecordStage.record(id))
      return id
    }
  }
}
