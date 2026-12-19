import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The one seam onto the operating system never hands the kernel a name whose
/// meaning the caller's working directory decides. The real spawner's checks
/// run against a real working directory with a real planted file; what would
/// start the program is a fake that records what it was handed, so "nothing
/// runs" is "nothing was handed on".
@Suite("workers.process.the-spawn-seam-refuses-a-non-absolute-image", .timeLimit(.minutes(1)))
struct TheSpawnSeamRefusesANonAbsoluteImageTests {
  let starter = MockSpawner()

  var spawner: any ProcessSpawning {
    ProcessSpawner(starting: starter)
  }

  // @use-case:workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.a-non-absolute-image-is-refused-by-its-own-name-and-nothing-runs
  @Test(arguments: ["impostor", "./impostor", "../work/impostor", "sub/impostor", ""])
  func `a non-absolute image is refused by its own name, and nothing runs`(
    image: String,
  ) async throws {
    let stage = try Stage()
    await #expect(throws: SpawnFailure.imageNotAbsolute(image)) {
      try await spawner.spawn(stage.spec(image))
    }
    #expect(await starter.specs.isEmpty, "the planted file was handed on to run")
  }

  // @use-case:end workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.a-non-absolute-image-is-refused-by-its-own-name-and-nothing-runs

  // @use-case:workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.the-refusal-precedes-the-working-directory-check
  @Test func `the refusal precedes the working directory check`() async throws {
    let stage = try Stage()
    // A missing directory would be its own refusal; the image is judged first,
    // so a configuration fault is never reported as an installation one.
    await #expect(throws: SpawnFailure.imageNotAbsolute("impostor")) {
      try await spawner.spawn(stage.spec("impostor", workingDirectory: "/no/such/dir"))
    }
  }

  // @use-case:end workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.the-refusal-precedes-the-working-directory-check

  // @use-case:workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.the-same-file-by-its-absolute-pathname-is-unaffected
  @Test func `the same file by its absolute pathname is unaffected`() async throws {
    let stage = try Stage()
    let spec = stage.spec(stage.plantedPath)
    _ = try await spawner.spawn(spec)
    #expect(await starter.specs == [spec])
  }

  // @use-case:end workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.the-same-file-by-its-absolute-pathname-is-unaffected

  // @use-case:workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.a-missing-absolute-program-keeps-its-existing-refusal
  @Test func `a missing absolute program keeps its existing refusal`() async throws {
    let stage = try Stage()
    await #expect(throws: SpawnFailure.noSuchExecutable("/no/such/program")) {
      try await spawner.spawn(stage.spec("/no/such/program"))
    }
    #expect(await starter.specs.isEmpty)
  }
  // @use-case:end workers.process.the-spawn-seam-refuses-a-non-absolute-image#unit-tests.a-missing-absolute-program-keeps-its-existing-refusal
}

private extension TheSpawnSeamRefusesANonAbsoluteImageTests {
  /// A working directory carrying an ordinary executable named `impostor`.
  struct Stage {
    let root: TemporaryRoot
    let plantedPath: String

    init() throws {
      root = try TemporaryRoot()
      let workspace = root.url.appending(path: "work")
      try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
      plantedPath = workspace.appending(path: "impostor").path
      try "#!/bin/sh\nexit 0\n"
        .write(toFile: plantedPath, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o700],
        ofItemAtPath: plantedPath,
      )
      let nested = workspace.appending(path: "sub")
      try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
      try FileManager.default.copyItem(
        atPath: plantedPath,
        toPath: nested.appending(path: "impostor").path,
      )
    }

    var workspace: String {
      root.url.appending(path: "work").path
    }

    func spec(_ image: String, workingDirectory: String? = nil) -> ProcessSpec {
      ProcessSpec(
        executable: image,
        arguments: [],
        environment: [:],
        workingDirectory: workingDirectory ?? workspace,
      )
    }
  }
}
