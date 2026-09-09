//: @use-case:workers.process.the_spawn_seam_refuses_a_non_absolute_image
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The one seam onto the operating system never hands the kernel a name whose
/// meaning the caller's working directory decides.
@Suite("workers.process.the_spawn_seam_refuses_a_non_absolute_image")
struct TheSpawnSeamRefusesANonAbsoluteImageTests {
  let spawner: any ProcessSpawning = ProcessSpawner()

  @Test(arguments: ["impostor", "./impostor", "../work/impostor", "sub/impostor", ""])
  func `a non-absolute image is refused by its own name, and nothing runs`(
    image: String,
  ) async throws {
    let stage = try Stage()
    await #expect(throws: SpawnFailure.imageNotAbsolute(image)) {
      try await spawner.spawn(stage.spec(image))
    }
    #expect(!stage.canaryExists, "the planted file ran")
  }

  @Test func `the refusal precedes the working directory check`() async throws {
    let stage = try Stage()
    // A missing directory would be its own refusal; the image is judged first,
    // so a configuration fault is never reported as an installation one.
    await #expect(throws: SpawnFailure.imageNotAbsolute("impostor")) {
      try await spawner.spawn(stage.spec("impostor", workingDirectory: "/no/such/dir"))
    }
  }

  @Test func `the same file by its absolute pathname is unaffected`() async throws {
    let stage = try Stage()
    let handle = try await spawner.spawn(stage.spec(stage.plantedPath))
    for await _ in handle.events {}
    #expect(stage.canaryExists)
  }

  @Test func `a missing absolute program keeps its existing refusal`() async throws {
    let stage = try Stage()
    await #expect(throws: SpawnFailure.noSuchExecutable("/no/such/program")) {
      try await spawner.spawn(stage.spec("/no/such/program"))
    }
  }
}

private extension TheSpawnSeamRefusesANonAbsoluteImageTests {
  /// A working directory carrying an ordinary executable named `impostor`,
  /// which writes a canary beside itself when it runs.
  struct Stage {
    let root: TemporaryRoot
    let plantedPath: String
    let canary: String

    init() throws {
      root = try TemporaryRoot()
      let workspace = root.url.appending(path: "work")
      try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
      plantedPath = workspace.appending(path: "impostor").path
      canary = workspace.appending(path: "canary").path
      try "#!/bin/sh\necho ran > '\(canary)'\n"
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

    var canaryExists: Bool {
      FileManager.default.fileExists(atPath: canary)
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

//: @use-case:end workers.process.the_spawn_seam_refuses_a_non_absolute_image
