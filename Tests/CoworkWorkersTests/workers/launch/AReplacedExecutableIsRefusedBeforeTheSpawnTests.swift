import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Layers that freeze a PATHNAME say nothing about the BYTES at it. The
/// snapshot records which file was there when the row was admitted, and the
/// launch re-reads it: a file that replaced the reviewed one is refused by
/// name, before any child exists.
@Suite("workers.launch.a-replaced-executable-is-refused-before-the-spawn")
struct AReplacedExecutableIsRefusedBeforeTheSpawnTests {
  // @use-case:workers.launch.a-replaced-executable-is-refused-before-the-spawn#unit-tests.an-impostor-at-the-admitted-path-is-refused-and-never-runs
  @Test func `an impostor at the admitted path is refused, and never runs`() async throws {
    let root = try TemporaryRoot()
    let canary = root.url.appending(path: "canary")
    let program = root.url.appending(path: "worker")
    try plant(program, touching: nil)
    let configuration = try load(program)
    #expect(
      configuration.clis["c"]?.executableDigest?.hasPrefix("sha256:") == true,
      "the snapshot recorded no identity to compare against",
    )
    try plant(program, touching: canary)

    let stage = try Stage(configuration)
    await #expect(throws: LaunchRefusal.self) { try await stage.launch() }

    let ending = try #require(await stage.records.read(stage.id)?.ending)
    #expect(ending.state == .failed)
    // The reason is the refusal's word; the path it names is kept beside it.
    #expect(ending.reason == "executable_replaced")
    #expect(ending.detail?.contains(program.path) == true)
    #expect(!FileManager.default.fileExists(atPath: canary.path))
  }

  // @use-case:end workers.launch.a-replaced-executable-is-refused-before-the-spawn#unit-tests.an-impostor-at-the-admitted-path-is-refused-and-never-runs

  // @use-case:workers.launch.a-replaced-executable-is-refused-before-the-spawn#unit-tests.the-admitted-executable-still-launches-and-the-seam-survives-a-refusal
  @Test func `the admitted executable still launches, and the seam survives a refusal`(
  ) async throws {
    let root = try TemporaryRoot()
    let program = root.url.appending(path: "worker")
    try plant(program, touching: nil)
    let configuration = try load(program)

    let first = try Stage(configuration, seed: 1)
    #expect(try await first.launch().settled().state == .succeeded)

    try plant(program, touching: root.url.appending(path: "canary"))
    let refused = try Stage(configuration, seed: 2)
    await #expect(throws: LaunchRefusal.self) { try await refused.launch() }

    try plant(program, touching: nil)
    let again = try Stage(configuration, seed: 3)
    #expect(try await again.launch().settled().state == .succeeded)
  }

  // @use-case:end workers.launch.a-replaced-executable-is-refused-before-the-spawn#unit-tests.the-admitted-executable-still-launches-and-the-seam-survives-a-refusal

  // @use-case:workers.launch.a-replaced-executable-is-refused-before-the-spawn#unit-tests.a-path-that-held-nothing-at-load-has-no-baseline-to-keep
  @Test func `a path that held nothing at load has no baseline to keep`() async throws {
    let root = try TemporaryRoot()
    let program = root.url.appending(path: "worker")
    let configuration = try load(program)
    #expect(configuration.clis["c"]?.executableDigest == nil, "absence became a baseline")
    try plant(program, touching: nil)

    let stage = try Stage(configuration)
    #expect(try await stage.launch().settled().state == .succeeded)
  }
  // @use-case:end workers.launch.a-replaced-executable-is-refused-before-the-spawn#unit-tests.a-path-that-held-nothing-at-load-has-no-baseline-to-keep
}

private extension AReplacedExecutableIsRefusedBeforeTheSpawnTests {
  /// Everything one launch of the loaded row needs, over the real spawner.
  struct Stage {
    let records = MemoryRecordStore()
    let output: MemoryOutputStore
    let launcher: Launcher
    let id: DispatchID

    init(_ configuration: any ConfigurationDescribing, seed: UInt64 = 1) throws {
      output = MemoryOutputStore(records: records)
      var random = SeededGenerator(seed: seed)
      id = DispatchID(minting: &random, at: seed)
      launcher = Launcher(
        configuration: configuration,
        records: records,
        output: output,
        spawner: ProcessSpawner(),
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/opt/cowork",
        files: MemoryLaunchFiles(),
      )
    }

    func launch() async throws(LaunchRefusal) -> any LaunchHandle {
      try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "Prove the image",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: "go"),
        ),
        as: "c",
      )
    }
  }

  /// A working program at `url`, replacing whatever was there with a NEW inode,
  /// which is what a package upgrade or a retargeted symlink produces.
  func plant(_ url: URL, touching canary: URL?) throws {
    try? FileManager.default.removeItem(at: url)
    let body = canary.map { ": > \($0.path)\n" } ?? ""
    try Data("#!/bin/sh\n\(body)exit 0\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
  }

  /// The snapshot, loaded the way a real configuration is.
  func load(_ program: URL) throws -> any ConfigurationDescribing {
    try #require(V1Loader().load([
      "schema": .integer(1),
      "cli": .table(["c": .table([
        "executable": .string(program.path),
        "args": .array([.string("{task}")]),
        "task_delivery": .string("argv"),
        "approval": .string("auto"),
        "output": .string("raw"),
        "verdict": .string("exit_code"),
      ])]),
    ]).configuration)
  }
}
