import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A standing file in the workspace is commit material: these workers run
/// `git add -A && git commit` as ordinary behaviour, and 0600 does not stop
/// the same user's git. So the carrier is cowork's own file, in cowork's own
/// records, and the worker is handed the path to it.
@Suite(
  "workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree",
  .timeLimit(.minutes(1)),
)
struct TheCarrierLivesInCoworksOwnRecordsAndNeverInTheUsersTreeTests {
  // @use-case:workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree#unit-tests.the-carrier-is-under-the-records-root-and-the-workspace-is-untouched
  @Test(arguments: [".cowork-standing.md", "nested/指示.md"])
  func `the carrier is under the records root and the workspace is untouched`(
    name: String,
  ) async throws {
    let stage = try Stage(name: name)
    let handle = try await stage.launch(workspace: stage.workspace.path)
    let carrier = stage.recordsRoot.appending(path: "standing")
      .appending(path: stage.id.value).appending(path: name)
    let written = try String(contentsOf: carrier, encoding: .utf8)
    let inTheWorkspace = try stage.everythingUnderTheWorkspace()
    #expect(written == DenialRule.ahead(of: Stage.prose))
    #expect(inTheWorkspace.isEmpty)
    let spec = try #require(await stage.spawner.specs.first)
    #expect(spec.arguments == ["-p", "do the thing", "--rules", carrier.path])
    #expect(carrier.path.hasPrefix(stage.recordsRoot.path))
    await handle.cancel()
    _ = try await handle.settled()
  }

  // @use-case:end workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree#unit-tests.the-carrier-is-under-the-records-root-and-the-workspace-is-untouched

  // @use-case:workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree#unit-tests.an-unconfined-dispatch-writes-its-carrier-and-launches
  @Test func `an unconfined dispatch writes its carrier and launches`() async throws {
    let stage = try Stage(name: ".cowork-standing.md")
    let handle = try await stage.launch(workspace: nil)
    let carrier = stage.recordsRoot.appending(path: "standing")
      .appending(path: stage.id.value).appending(path: ".cowork-standing.md")
    let written = try String(contentsOf: carrier, encoding: .utf8)
    #expect(written == DenialRule.ahead(of: Stage.prose))
    #expect(await stage.spawner.specs.count == 1)
    await handle.cancel()
    _ = try await handle.settled()
  }

  // @use-case:end workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree#unit-tests.an-unconfined-dispatch-writes-its-carrier-and-launches

  // @use-case:workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree#unit-tests.the-carrier-is-owner-only-and-so-is-the-directory-holding-it
  @Test func `the carrier is owner-only and so is the directory holding it`() async throws {
    let stage = try Stage(name: ".cowork-standing.md")
    let handle = try await stage.launch(workspace: stage.workspace.path)
    let directory = stage.recordsRoot.appending(path: "standing")
      .appending(path: stage.id.value)
    let carrier = directory.appending(path: ".cowork-standing.md")
    let file = try Stage.mode(of: carrier)
    let folder = try Stage.mode(of: directory)
    #expect(file == 0o600)
    #expect(folder == 0o700)
    await handle.cancel()
    _ = try await handle.settled()
  }
  // @use-case:end workers.standing.the-carrier-lives-in-coworks-own-records-and-never-in-the-users-tree#unit-tests.the-carrier-is-owner-only-and-so-is-the-directory-holding-it
}

// MARK: - Helpers

private extension TheCarrierLivesInCoworksOwnRecordsAndNeverInTheUsersTreeTests {
  struct Stage {
    static let prose = "# Standing\nBe brief. 指示\t \n"
    let root: TemporaryRoot
    let records: FileRecordStore
    /// Cowork's own records root, spelled here rather than asked of the code.
    let recordsRoot: URL
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(120)))
    let workspace: URL
    let id = RecordStage.mint(seed: 7)
    private let launcher: Launcher

    init(name: String) throws {
      root = try TemporaryRoot()
      recordsRoot = root.url.appending(path: "records")
      records = FileRecordStore(root: recordsRoot)
      workspace = root.url.appending(path: "workspace")
      try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
      var row = LaunchStage.minimalRow()
      row.standingFile = "{workspace}/" + name
      row.standingArgs = ["--rules", "{standing_file}"]
      launcher = Launcher(
        configuration: MockScriptedConfiguration.oneRow(row),
        records: records,
        output: FileOutputStore(root: recordsRoot),
        spawner: spawner,
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/unused",
        files: LaunchFileWriter(records: records),
        clock: ManualClock(),
      )
    }

    func launch(workspace: String?) async throws -> any LaunchHandle {
      try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "carrier location",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: "do the thing", workspace: workspace),
          standingText: Self.prose,
        ),
        as: "c",
      )
    }

    /// Every path under the granted workspace, whatever it is called.
    func everythingUnderTheWorkspace() throws -> [String] {
      try FileManager.default.subpathsOfDirectory(atPath: workspace.path)
    }

    static func mode(of url: URL) throws -> Int {
      let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
      return (attributes[.posixPermissions] as? Int) ?? -1
    }
  }
}
