import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The real spawner's checks, run against the real filesystem, with what would
/// start the program replaced by a fake that records whether it was asked: a
/// refusal must come before anything is started. The fake spawner refuses the
/// same way, so a launcher test on the fake proves something true of the real
/// one.
@Suite("workers.process.a-missing-program-or-directory-is-refused-by-path", .timeLimit(.minutes(1)))
struct AMissingProgramOrDirectoryIsRefusedByPathTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:workers.process.a-missing-program-or-directory-is-refused-by-path#unit-tests.a-program-that-is-not-there-is-refused-by-path
  @Test(arguments: Adopter.allCases)
  func `a program that is not there is refused by path`(adopter: Adopter) async throws {
    let starter = MockSpawner()
    let spawner: any ProcessSpawning = switch adopter {
    case .real:
      ProcessSpawner(starting: starter)
    case .fake:
      MockSpawner(fallback: MockSpawner.Script(refusal: .noSuchExecutable("/no/such/program")))
    }
    let spec = ProcessSpec(executable: "/no/such/program", arguments: [], environment: [:])

    await #expect(throws: SpawnFailure.noSuchExecutable("/no/such/program")) {
      try await spawner.spawn(spec)
    }
    #expect(await starter.specs.isEmpty, "nothing was started")
  }

  // @use-case:end workers.process.a-missing-program-or-directory-is-refused-by-path#unit-tests.a-program-that-is-not-there-is-refused-by-path

  // @use-case:workers.process.a-missing-program-or-directory-is-refused-by-path#unit-tests.a-directory-that-is-not-there-is-refused-by-path
  @Test func `a directory that is not there is refused by path`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let starter = MockSpawner()
    let spec = ProcessSpec(
      executable: harness.executable,
      arguments: [],
      environment: [:],
      workingDirectory: "/no/such/dir",
    )

    await #expect(throws: SpawnFailure.noSuchDirectory("/no/such/dir")) {
      try await ProcessSpawner(starting: starter).spawn(spec)
    }
    #expect(await starter.specs.isEmpty, "nothing was started")
  }
  // @use-case:end workers.process.a-missing-program-or-directory-is-refused-by-path#unit-tests.a-directory-that-is-not-there-is-refused-by-path
}
