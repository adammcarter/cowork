import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Two dispatches on one row once resolved to one mutable pathname: B replaced
/// A's instructions, then B's settlement removed the file A still needed. The
/// dispatch id is in the path, so there is no shared name to contend for.
@Suite(
  "workers.standing.the-carrier-path-is-claimed-by-one-dispatch-and-never-shared",
  .timeLimit(.minutes(1)),
)
struct TheCarrierPathIsClaimedByOneDispatchAndNeverSharedTests {
  // @use-case:workers.standing.the-carrier-path-is-claimed-by-one-dispatch-and-never-shared#unit-tests.a-second-dispatch-neither-overwrites-nor-removes-the-first-s-rules
  @Test func `a second dispatch neither overwrites nor removes the first's rules`() async throws {
    let stage = try Stage()
    let first = RecordStage.mint(seed: 1)
    let second = RecordStage.mint(seed: 2)
    let running = try await stage.launch(first, prose: "rules for A")
    let beside = try await stage.launch(second, prose: "rules for B")

    #expect(stage.carrier(first) != stage.carrier(second))
    // A is still running while B exists: this is the finding itself.
    let aFirst = try stage.read(first)
    let bFirst = try stage.read(second)
    #expect(aFirst == DenialRule.ahead(of: "rules for A"))
    #expect(bFirst == DenialRule.ahead(of: "rules for B"))

    await beside.cancel()
    _ = try await beside.settled()
    let aAgain = try stage.read(first)
    #expect(aAgain == DenialRule.ahead(of: "rules for A"))
    #expect(!FileManager.default.fileExists(atPath: stage.carrier(second).path))
    await running.cancel()
    _ = try await running.settled()
    #expect(!FileManager.default.fileExists(atPath: stage.carrier(first).path))
  }

  // @use-case:end workers.standing.the-carrier-path-is-claimed-by-one-dispatch-and-never-shared#unit-tests.a-second-dispatch-neither-overwrites-nor-removes-the-first-s-rules

  // @use-case:workers.standing.the-carrier-path-is-claimed-by-one-dispatch-and-never-shared#unit-tests.eight-dispatches-at-once-each-get-their-own-carrier
  @Test(.soak) func `eight dispatches at once each get their own carrier`() async throws {
    let stage = try Stage()
    let ids = (1 ... 8).map { RecordStage.mint(seed: UInt64($0)) }
    let handles = try await withThrowingTaskGroup(
      of: (DispatchID, any LaunchHandle).self,
      returning: [(DispatchID, any LaunchHandle)].self,
    ) { group in
      for id in ids {
        group.addTask { try await (id, stage.launch(id, prose: "rules " + id.value)) }
      }
      var started: [(DispatchID, any LaunchHandle)] = []
      for try await one in group {
        started.append(one)
      }
      return started
    }
    #expect(Set(ids.map { stage.carrier($0).path }).count == ids.count)
    for id in ids {
      let prose = try stage.read(id)
      #expect(prose == DenialRule.ahead(of: "rules " + id.value))
    }
    for (_, handle) in handles {
      await handle.cancel()
      _ = try await handle.settled()
    }
  }
  // @use-case:end workers.standing.the-carrier-path-is-claimed-by-one-dispatch-and-never-shared#unit-tests.eight-dispatches-at-once-each-get-their-own-carrier
}

// MARK: - Helpers

private extension TheCarrierPathIsClaimedByOneDispatchAndNeverSharedTests {
  struct Stage {
    let root: TemporaryRoot
    let records: FileRecordStore
    /// Cowork's own records root, spelled here rather than asked of the code.
    let recordsRoot: URL
    private let launcher: Launcher

    init() throws {
      root = try TemporaryRoot()
      recordsRoot = root.url.appending(path: "records")
      records = FileRecordStore(root: recordsRoot)
      var row = LaunchStage.minimalRow()
      row.standingFile = "{workspace}/standing.md"
      row.standingArgs = ["--rules", "{standing_file}"]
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

    func launch(_ id: DispatchID, prose: String) async throws -> any LaunchHandle {
      try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "one carrier each",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: "task"),
          standingText: prose,
        ),
        as: "c",
      )
    }

    func carrier(_ id: DispatchID) -> URL {
      recordsRoot.appending(path: "standing").appending(path: id.value)
        .appending(path: "standing.md")
    }

    func read(_ id: DispatchID) throws -> String {
      try String(contentsOf: carrier(id), encoding: .utf8)
    }
  }
}
