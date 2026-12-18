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

@Suite("backends.proof.workspaces-are-cleaned", .timeLimit(.minutes(1)))
struct WorkspacesAreCleanedTests {
  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.failure-cleanup
  @Test func `failure cleanup`() async throws {
    let files = MockProofFiles()
    let runner = MockBackendProgram { _ in throw BackendFailure.timeout }
    let proof = try await BackendFixtures.service(programs: runner, files: files).prove(
      BackendFixtures.config(), backend: "c",
    )
    #expect(!proof.proven)
    #expect(await files.made.count == 2)
    #expect(await files.made == files.removed)
    #expect(await Set(files.made).count == 2)
  }

  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.failure-cleanup

  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.cleanup-refusal
  @Test func `cleanup refusal`() async {
    await #expect(throws: BackendFailure.cleanupFailed) {
      try await BackendFixtures.service(files: MockProofFiles(failRemove: true)).prove(
        BackendFixtures.config(), backend: "c",
      )
    }
  }

  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.cleanup-refusal

  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.regular-file-only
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

  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.regular-file-only

  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.concurrent-proofs
  @Test(.soak) func `concurrent proofs`() async throws {
    let files = MockProofFiles()
    let runner = MockBackendProgram { spec in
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

  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.concurrent-proofs

  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.workspace-refusal
  @Test func `workspace refusal`() async throws {
    let programs = MockBackendProgram()
    let proof = try await BackendFixtures.service(
      programs: programs,
      files: MockProofFiles(failCreate: true),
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

  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.workspace-refusal

  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.fifo-does-not-block
  @Test func `fifo does not block`() async throws {
    let files = proofFiles()
    let root = try await files.create()
    #expect(mkfifo(root + "/fifo", 0o600) == 0)
    #expect(try await files.read(root + "/fifo", bytes: 32) == nil)
    try await files.remove(root)
  }

  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.fifo-does-not-block

  // @use-case:backends.proof.workspaces-are-cleaned#unit-tests.cancellation-cleans
  @Test func `cancellation cleans`() async throws {
    let files = MockProofFiles()
    let running = Tally()
    // A worker that never finishes on its own: only the cancellation ends it.
    let programs = MockBackendProgram { _ in
      running.add("running")
      await Tally.untilCancelled()
      throw CancellationError()
    }
    let task = Task {
      try await BackendFixtures.service(programs: programs, files: files).prove(
        BackendFixtures.config(), backend: "c",
      )
    }
    await running.reach("running", 1)
    try #require(running.count("running") == 1)
    task.cancel()
    await #expect(throws: BackendFailure.cancelled) { try await task.value }
    #expect(await files.made.count == 1)
    #expect(await files.made == files.removed)
  }
  // @use-case:end backends.proof.workspaces-are-cleaned#unit-tests.cancellation-cleans
}
