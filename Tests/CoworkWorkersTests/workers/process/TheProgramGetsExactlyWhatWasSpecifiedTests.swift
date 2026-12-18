import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What the spawner hands on to be started is exactly what it was given: its
/// checks read the spec and change nothing in it. What starts the program is
/// a fake that records the spec. That a real child receives it item for item
/// is the operating system's part, and no longer swift test's to prove.
@Suite("workers.process.the-program-gets-exactly-what-was-specified", .timeLimit(.minutes(1)))
struct TheProgramGetsExactlyWhatWasSpecifiedTests {
  // @use-case:workers.process.the-program-gets-exactly-what-was-specified#unit-tests.arguments-environment-stdin-and-directory-arrive-exactly-as-specified
  @Test func `arguments, environment, stdin and directory are handed on exactly as specified`(
  ) async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let place = root.url.appendingPathComponent("place", isDirectory: true)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let starter = MockSpawner()
    let spec = ProcessSpec(
      executable: harness.executable,
      arguments: ["--flag", "two words", "", "λ 🙂", "line\nbreak"],
      environment: ["PATH": "/usr/bin:/bin", "A": "1", "EMPTY": ""],
      workingDirectory: place.path,
      stdin: Data("the task\n".utf8),
    )

    _ = try await ProcessSpawner(starting: starter).spawn(spec)

    #expect(await starter.specs == [spec])
  }
  // @use-case:end workers.process.the-program-gets-exactly-what-was-specified#unit-tests.arguments-environment-stdin-and-directory-arrive-exactly-as-specified
}
