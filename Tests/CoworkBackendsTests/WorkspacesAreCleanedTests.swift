//: @use-case:backends.proof.workspaces_are_cleaned
import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("backends.proof.workspaces_are_cleaned")
struct WorkspacesAreCleanedTests {
  @Test func `failure cleanup`() async throws {
    let files = FakeProofFiles()
    let runner = FakeBackendProgram { _ in throw BackendFailure.timeout }
    let proof = try await BackendFixtures.service(programs: runner, files: files).prove(
      BackendFixtures.config(), backend: "c",
    )
    #expect(!proof.proven)
    #expect(await files.made.count == 2)
    #expect(await files.made == files.removed)
    #expect(await Set(files.made).count == 2)
  }

  @Test func `cleanup refusal`() async {
    await #expect(throws: BackendFailure.cleanupFailed) {
      try await BackendFixtures.service(files: FakeProofFiles(failRemove: true)).prove(
        BackendFixtures.config(), backend: "c",
      )
    }
  }

  @Test func `regular file only`() async throws {
    let files = proofFiles()
    let root = try await files.create()
    let file = root + "/proof"
    try Data("nonce\n".utf8).write(to: URL(filePath: file))
    #expect(try await files.read(file, bytes: 32) == Data("nonce\n".utf8))
    try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: file)
    #expect(try await files.read(root + "/link", bytes: 32) == nil)
    #expect(try await files.read(root, bytes: 32) == nil)
    await #expect(throws: BackendFailure.responseTooLarge) { try await files.read(file, bytes: 2) }
    try await files.remove(root)
    #expect(!FileManager.default.fileExists(atPath: root))
  }

  @Test(.soak) func `concurrent proofs`() async throws {
    let files = FakeProofFiles()
    let runner = FakeBackendProgram { spec in
      await files.write(task: spec.arguments.last ?? "")
      return BackendFixtures.reply("")
    }
    let service = BackendFixtures.service(programs: runner, files: files)
    try await withThrowingTaskGroup(of: Bool.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { try await service.prove(
          BackendFixtures.config(),
          backend: "c",
        ).proven }
      }
      for try await proven in group {
        #expect(proven)
      }
    }
    #expect(await Set(files.made).count == 100)
    #expect(await Set(files.made) == Set(files.removed))
  }

  @Test func `workspace refusal`() async throws {
    let programs = FakeBackendProgram()
    let proof = try await BackendFixtures.service(
      programs: programs,
      files: FakeProofFiles(failCreate: true),
    ).prove(
      BackendFixtures.config(),
      backend: "c",
    )
    #expect(proof.attempts.map(\.ending) == [
      "workspace_failed",
      "workspace_failed",
    ])
    #expect(await programs.specs.isEmpty)
  }

  @Test func `fifo does not block`() async throws {
    let files = proofFiles()
    let root = try await files.create()
    #expect(mkfifo(root + "/fifo", 0o600) == 0)
    #expect(try await files.read(root + "/fifo", bytes: 32) == nil)
    try await files.remove(root)
  }

  @Test func `cancellation cleans`() async throws {
    let files = FakeProofFiles()
    let programs = FakeBackendProgram { _ in
      try await Task.sleep(for: .seconds(30))
      return BackendFixtures.reply("")
    }
    let task = Task {
      try await BackendFixtures.service(programs: programs, files: files).prove(
        BackendFixtures.config(), backend: "c",
      )
    }
    for _ in 0 ..< 10000 {
      if await !programs.specs.isEmpty {
        break
      }
      await Task.yield()
    }
    task.cancel()
    await #expect(throws: BackendFailure.cancelled) { try await task.value }
    #expect(await files.made.count == 1)
    #expect(await files.made == files.removed)
  }
}

//: @use-case:end backends.proof.workspaces_are_cleaned
