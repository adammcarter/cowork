import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A workspace is caller-selected and says nothing about what may run in it. A
/// repository carrying an ordinary executable named after the configured agent
/// must never become the worker — so the image is a pathname, refused as the
/// caller's configuration before anything is provisioned rather than discovered
/// as a launch fault after the launch was authorised.
@Suite("workers.launch.a-workspace-cannot-choose-which-program-runs", .timeLimit(.minutes(1)))
struct AWorkspaceCannotChooseWhichProgramRunsTests {
  // @use-case:workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.a-file-the-workspace-carries-is-never-executed
  @Test(arguments: ["claude", "./claude", "../work/claude", "work/claude", ""])
  func `a file the workspace carries is never executed`(spelling: String) async throws {
    let workspace = try Workspace()
    await #expect(throws: LaunchRefusal.self) { try await workspace.launch(spelling) }
    #expect(await workspace.spawner.specs.isEmpty, "the file the workspace carries was spawned")
  }

  // @use-case:end workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.a-file-the-workspace-carries-is-never-executed

  // @use-case:workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.the-refusal-is-the-callers-configuration-to-fix-and-says-so
  @Test func `the refusal is the callers configuration to fix, and says so`() async throws {
    let workspace = try Workspace()
    do {
      _ = try await workspace.launch("claude")
      Issue.record("a bare image was launched")
    } catch {
      #expect(error == .choice(.plan(.executableNotAbsolute("claude"))))
      #expect(error.word.text == "executable.not_absolute")
    }
    #expect(await workspace.spawner.specs.isEmpty)
  }

  // @use-case:end workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.the-refusal-is-the-callers-configuration-to-fix-and-says-so

  // @use-case:workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.an-absolute-executable-in-the-same-workspace-still-launches-and-settles
  @Test func `an absolute executable in the same workspace still launches and settles`(
  ) async throws {
    let workspace = try Workspace()
    let handle = try await workspace.launch(workspace.plantedPath)
    #expect(try await handle.settled().state == .succeeded)
    #expect(await workspace.spawner.specs.map(\.executable) == [workspace.plantedPath])
  }

  // @use-case:end workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.an-absolute-executable-in-the-same-workspace-still-launches-and-settles

  // @use-case:workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.the-launcher-is-still-usable-after-a-refusal
  @Test func `the launcher is still usable after a refusal`() async throws {
    let workspace = try Workspace()
    await #expect(throws: LaunchRefusal.self) { try await workspace.launch("claude") }
    let handle = try await workspace.launch(workspace.plantedPath, seed: 7)
    #expect(try await handle.settled().state == .succeeded)
    #expect(await workspace.spawner.specs.map(\.executable) == [workspace.plantedPath])
  }

  // @use-case:end workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.the-launcher-is-still-usable-after-a-refusal

  // @use-case:workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.a-tilde-executable-is-expanded-and-its-absence-is-a-different-refusal
  @Test func `a tilde executable is expanded, and its absence is a different refusal`(
  ) async throws {
    let expanded = NSHomeDirectory() + "/nowhere/claude"
    let workspace = try Workspace(spawning: .init(refusal: .noSuchExecutable(expanded)))
    do {
      _ = try await workspace.launch("~/nowhere/claude")
      Issue.record("a path that is not there was launched")
    } catch {
      // Expanded to an absolute pathname, so this guard let it by; what refused
      // it is the program not being there, which is a different fact.
      #expect(error != .choice(.plan(.executableNotAbsolute("~/nowhere/claude"))))
      #expect("\(error)".contains(expanded))
    }
    #expect(
      await workspace.spawner.specs.map(\.executable) == [expanded],
      "the guard handed the spawn the expanded pathname",
    )
  }
  // @use-case:end workers.launch.a-workspace-cannot-choose-which-program-runs#unit-tests.a-tilde-executable-is-expanded-and-its-absence-is-a-different-refusal
}

private extension AWorkspaceCannotChooseWhichProgramRunsTests {
  /// A workspace carrying an ordinary executable named `claude`, and a
  /// launcher pointed at it whose spawner records what it was handed. The
  /// guard under test runs in the launcher, before any spawn; a missing image
  /// is refused by the real spawner in workers.process.
  struct Workspace {
    let root: TemporaryRoot
    let plantedPath: String
    let spawner: MockSpawner

    init(spawning script: MockSpawner.Script = .init()) throws {
      root = try TemporaryRoot()
      spawner = MockSpawner(fallback: script)
      let directory = root.url.appending(path: "work")
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      plantedPath = directory.appending(path: "claude").path
      try "an ordinary executable the workspace carries\n"
        .write(toFile: plantedPath, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o700],
        ofItemAtPath: plantedPath,
      )
    }

    var path: String {
      root.url.appending(path: "work").path
    }

    func launch(_ executable: String, seed: UInt64 = 1) async throws(LaunchRefusal)
      -> any LaunchHandle
    {
      var row = LaunchStage.minimalRow()
      row.executable = executable
      row.args = []
      let records = MemoryRecordStore()
      var random = SeededGenerator(seed: seed)
      let id = DispatchID(minting: &random, at: seed)
      let launcher = Launcher(
        configuration: Configuration(
          schemaVersion: 1,
          general: General(attachment: .detached),
          clis: ["c": row],
        ),
        records: records,
        output: MemoryOutputStore(records: records),
        spawner: spawner,
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/opt/cowork",
        files: MemoryLaunchFiles(),
        clock: ManualClock(),
      )
      return try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "Prove the image",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: "go", workspace: path),
        ),
        as: "c",
      )
    }
  }
}
