import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Settlement reports cleanup as an observed outcome rather than assuming a
/// removal it may not have performed. Three words, each reachable, each meaning
/// one thing — a word no journey can reach is a word an implementation is free
/// to leave unbuilt, and a caller branching on it waits for ever.
@Suite("workers.standing.cleanup-says-removed-already-absent-or-failed", .timeLimit(.minutes(1)))
struct CleanupSaysRemovedAlreadyAbsentOrFailedTests {
  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.an-untouched-carrier-settles-as-removed-and-the-prose-is-gone
  @Test func `an untouched carrier settles as removed and the prose is gone`() async throws {
    let stage = try Stage()
    let handle = try await stage.launch(prose: "rules")
    await handle.cancel()
    _ = try await handle.settled()
    #expect(try await stage.records.read(stage.id)?.completion?.standingCleanup == .removed)
    #expect(!FileManager.default.fileExists(atPath: stage.carrier.path))
  }

  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.an-untouched-carrier-settles-as-removed-and-the-prose-is-gone

  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-carrier-the-worker-deleted-settles-as-already-absent
  @Test func `a carrier the worker deleted settles as already absent`() async throws {
    let stage = try Stage()
    let handle = try await stage.launch(prose: "rules")
    try FileManager.default.removeItem(at: stage.carrier)
    await handle.cancel()
    _ = try await handle.settled()
    let completion = try #require(await stage.records.read(stage.id)?.completion)
    #expect(completion.standingCleanup == .alreadyAbsent)
    #expect(completion.standingCleanup != .removed)
    #expect(completion.standingCleanup != .failed)
  }

  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-carrier-the-worker-deleted-settles-as-already-absent

  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-pathname-the-worker-replaced-settles-as-already-absent-intact
  @Test func `a pathname the worker replaced settles as already absent, intact`() async throws {
    let stage = try Stage()
    let handle = try await stage.launch(prose: "rules")
    try FileManager.default.removeItem(at: stage.carrier)
    try Data("the worker's own file".utf8).write(to: stage.carrier)
    await handle.cancel()
    _ = try await handle.settled()
    #expect(try await stage.records.read(stage.id)?.completion?.standingCleanup == .alreadyAbsent)
    let survivor = try Data(contentsOf: stage.carrier)
    #expect(survivor == Data("the worker's own file".utf8))
  }

  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-pathname-the-worker-replaced-settles-as-already-absent-intact

  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-carrier-that-cannot-be-unlinked-settles-as-failed-and-still-completes
  @Test func `a carrier that cannot be unlinked settles as failed and still completes`(
  ) async throws {
    let stage = try Stage()
    let handle = try await stage.launch(prose: "rules")
    let directory = stage.carrier.deletingLastPathComponent()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: directory.path,
      )
    }
    await handle.cancel()
    _ = try await handle.settled()
    let completion = try #require(await stage.records.read(stage.id)?.completion)
    #expect(completion.standingCleanup == .failed)
    #expect(FileManager.default.fileExists(atPath: stage.carrier.path))
    #expect(try await stage.records.read(stage.id)?.settlementFault == nil)
  }

  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-carrier-that-cannot-be-unlinked-settles-as-failed-and-still-completes

  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-row-that-carries-no-standing-text-has-no-cleanup-word-at-all
  @Test func `a row that carries no standing text has no cleanup word at all`() async throws {
    let stage = try Stage(carries: false)
    let handle = try await stage.launch(prose: nil)
    await handle.cancel()
    _ = try await handle.settled()
    #expect(try await stage.records.read(stage.id)?.completion?.standingCleanup == nil)
  }

  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-row-that-carries-no-standing-text-has-no-cleanup-word-at-all

  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-carrier-holding-only-cowork-s-rule-is-still-removed-and-still-says-so
  @Test func `a carrier holding only cowork's rule is still removed and still says so`(
  ) async throws {
    let stage = try Stage()
    let handle = try await stage.launch(prose: nil)
    await handle.cancel()
    _ = try await handle.settled()
    #expect(try await stage.records.read(stage.id)?.completion?.standingCleanup == .removed)
    #expect(!FileManager.default.fileExists(atPath: stage.carrier.path))
  }

  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.a-carrier-holding-only-cowork-s-rule-is-still-removed-and-still-says-so

  // @use-case:workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.the-three-words-stay-three-distinct-spellings-in-a-record
  @Test func `the three words stay three distinct spellings in a record`() {
    #expect(Set(StandingCleanup.allCases.map(\.rawValue)) == [
      "removed",
      "already_absent",
      "failed",
    ])
  }
  // @use-case:end workers.standing.cleanup-says-removed-already-absent-or-failed#unit-tests.the-three-words-stay-three-distinct-spellings-in-a-record
}

// MARK: - Helpers

private extension CleanupSaysRemovedAlreadyAbsentOrFailedTests {
  struct Stage {
    let root: TemporaryRoot
    let records: FileRecordStore
    /// Cowork's own records root, spelled here rather than asked of the code.
    let recordsRoot: URL
    let id = RecordStage.mint(seed: 11)
    private let launcher: Launcher

    init(carries: Bool = true) throws {
      root = try TemporaryRoot()
      recordsRoot = root.url.appending(path: "records")
      records = FileRecordStore(root: recordsRoot)
      var row = LaunchStage.minimalRow()
      if carries {
        row.standingFile = "{workspace}/standing.md"
        row.standingArgs = ["--rules", "{standing_file}"]
      }
      launcher = Launcher(
        configuration: MockScriptedConfiguration.oneRow(row),
        records: records,
        output: FileOutputStore(root: recordsRoot),
        spawner: MockSpawner(fallback: .init(lingers: .seconds(120))),
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/unused",
        files: LaunchFileWriter(records: records),
        clock: ManualClock(),
      )
    }

    var carrier: URL {
      recordsRoot.appending(path: "standing").appending(path: id.value)
        .appending(path: "standing.md")
    }

    func launch(prose: String?) async throws -> any LaunchHandle {
      try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "cleanup vocabulary",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: "task"),
          standingText: prose,
        ),
        as: "c",
      )
    }
  }
}
