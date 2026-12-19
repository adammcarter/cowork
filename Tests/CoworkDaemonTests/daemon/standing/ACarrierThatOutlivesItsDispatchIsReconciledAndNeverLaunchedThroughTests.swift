import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

/// A SIGKILL between writing the carrier and settling leaves the prose on disk.
/// A station that only reconciled on its way into a dispatch would leave that
/// residue reachable by whatever started first, so the sweep is at startup —
/// and a station that swept everything would pull the rules out from under a
/// worker still running.
@Suite(
  "daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through",
)
struct ACarrierThatOutlivesItsDispatchIsReconciledAndNeverLaunchedThroughTests {
  // @use-case:daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.orphans-go-a-live-dispatch-s-carrier-stays-and-nothing-was-dispatched
  @Test func `orphans go, a live dispatch's carrier stays, and nothing was dispatched`(
  ) async throws {
    let stage = try await Stage()
    let notes = await stage.reconcile()

    #expect(!FileManager.default.fileExists(atPath: stage.carrier(stage.completed).path))
    #expect(!FileManager.default.fileExists(atPath: stage.carrier(stage.unknown).path))
    let live = try String(contentsOf: stage.carrier(stage.running), encoding: .utf8)
    #expect(live == "live rules")
    #expect(notes.isEmpty)
  }

  // @use-case:end daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.orphans-go-a-live-dispatch-s-carrier-stays-and-nothing-was-dispatched

  // @use-case:daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.residue-that-will-not-go-is-a-note-never-a-claimed-removal
  @Test func `residue that will not go is a note, never a claimed removal`() async throws {
    let stage = try await Stage()
    let directory = stage.carrier(stage.completed).deletingLastPathComponent()
    try FileManager.default.setAttributes(
      [.immutable: true], ofItemAtPath: directory.path,
    )
    defer {
      try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: directory.path)
    }
    let notes = await stage.reconcile()
    #expect(notes.count == 1)
    #expect(notes.first?.contains(stage.completed.value) == true)
    #expect(FileManager.default.fileExists(atPath: stage.carrier(stage.completed).path))
  }

  // @use-case:end daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.residue-that-will-not-go-is-a-note-never-a-claimed-removal

  // @use-case:daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.an-entry-that-is-not-a-dispatch-id-is-reported-rather-than-removed
  @Test func `an entry that is not a dispatch id is reported rather than removed`() async throws {
    let stage = try await Stage()
    let stranger = stage.root.url.appending(path: "standing").appending(path: "not-an-id")
    try FileManager.default.createDirectory(at: stranger, withIntermediateDirectories: true)
    let notes = await stage.reconcile()
    #expect(notes.contains { $0.contains("not-an-id") })
    #expect(FileManager.default.fileExists(atPath: stranger.path))
  }

  // @use-case:end daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.an-entry-that-is-not-a-dispatch-id-is-reported-rather-than-removed

  // @use-case:daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.a-root-with-no-standing-tree-at-all-reconciles-quietly
  @Test func `a root with no standing tree at all reconciles quietly`() async throws {
    let root = try TemporaryRoot()
    let notes = await StandingReconciliation(
      root: root.url, records: FileRecordStore(root: root.url),
    ).reconcile()
    #expect(notes.isEmpty)
  }
  // @use-case:end daemon.standing.a-carrier-that-outlives-its-dispatch-is-reconciled-and-never-launched-through#unit-tests.a-root-with-no-standing-tree-at-all-reconciles-quietly
}

// MARK: - Helpers

private extension ACarrierThatOutlivesItsDispatchIsReconciledAndNeverLaunchedThroughTests {
  struct Stage {
    let root: TemporaryRoot
    let records: FileRecordStore
    let completed = RecordStage.mint(seed: 1)
    let running = RecordStage.mint(seed: 2)
    let unknown = RecordStage.mint(seed: 3)

    init() async throws {
      root = try TemporaryRoot()
      records = FileRecordStore(root: root.url)
      try await records.create(RecordStage.record(completed))
      try await records.end(completed, with: Ending(state: .succeeded, at: Date()))
      try await records.complete(
        completed, with: Completion(at: Date(), processObserved: true),
      )
      try await records.create(RecordStage.record(running))
      try write("dead rules", for: completed)
      try write("live rules", for: running)
      try write("nobody's rules", for: unknown)
    }

    func carrier(_ id: DispatchID) -> URL {
      root.url.appending(path: "standing").appending(path: id.value)
        .appending(path: "standing.md")
    }

    func reconcile() async -> [String] {
      await StandingReconciliation(root: root.url, records: records).reconcile()
    }

    private func write(_ prose: String, for id: DispatchID) throws {
      let file = carrier(id)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
      )
      try Data(prose.utf8).write(to: file)
    }
  }
}
