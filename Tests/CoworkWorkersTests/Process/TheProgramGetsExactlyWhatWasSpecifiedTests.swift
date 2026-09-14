//: @use-case:workers.process.the_program_gets_exactly_what_was_specified
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What is true of the real spawner alone: a script records exactly what it was
/// handed. What every spawner shares is in the contract suite.
@Suite("workers.process.the_program_gets_exactly_what_was_specified")
struct TheProgramGetsExactlyWhatWasSpecifiedTests {
  let spawner: any ProcessSpawning = ProcessSpawner()

  @Test func `arguments, environment, stdin and directory arrive exactly as specified`(
  ) async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let place = root.url.appendingPathComponent("place", isDirectory: true)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let spec = ProcessSpec(
      executable: harness.executable,
      arguments: ["--flag", "two words", "", "λ 🙂", "line\nbreak"],
      environment: ["PATH": "/usr/bin:/bin", "A": "1", "EMPTY": ""],
      workingDirectory: place.path,
      stdin: Data("the task\n".utf8),
    )
    let handle = try await spawner.spawn(spec)
    let ending = await drain(handle).ending
    #expect(ending == .exited(0))
    let recording = try harness.recording()
    #expect(recording.arguments == spec.arguments)
    #expect(recording.environment["A"] == "1")
    #expect(recording.environment["EMPTY"]?.isEmpty == true)
    #expect(recording.environment["PATH"] == "/usr/bin:/bin")
    let shellOwn: Set = ["PWD", "SHLVL", "_", "OLDPWD"]
    let stray = Set(recording.environment.keys).subtracting(spec.environment.keys)
      .subtracting(shellOwn)
    #expect(stray.isEmpty, "nothing beyond the spec and what sh itself sets: \(stray.sorted())")
    #expect(recording.stdin == Data("the task\n".utf8))
    #expect(recording.workingDirectory == place.path)
  }
}

// MARK: - Helpers

private extension TheProgramGetsExactlyWhatWasSpecifiedTests {
  struct Drained {
    var stdout = Data()
    var stderr = Data()
    var ending: ProcessEvent?
    var endingWasLast = true
  }

  static func spec(_ harness: FakeHarness, stdin: Data? = Data("in".utf8)) -> ProcessSpec {
    ProcessSpec(
      executable: harness.executable,
      arguments: [],
      environment: ["PATH": "/usr/bin:/bin"],
      stdin: stdin,
    )
  }

  func drain(_ handle: any ProcessHandle) async -> Drained {
    var drained = Drained()
    for await event in handle.events {
      switch event {
      case let .output(.stdout, data):
        drained.stdout.append(data)
        if drained.ending != nil {
          drained.endingWasLast = false
        }
      case let .output(.stderr, data):
        drained.stderr.append(data)
        if drained.ending != nil {
          drained.endingWasLast = false
        }
      // A pipe reader names only the two channels it reads. A transcript is a
      // destination chosen after the bytes are in hand, never a source.
      case .output(.transcript, _):
        break
      case .exited, .signalled:
        drained.ending = event
      }
    }
    return drained
  }
}

//: @use-case:end workers.process.the_program_gets_exactly_what_was_specified
