//: @use-case:workers.process.a_missing_program_or_directory_is_refused_by_path
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What every `ProcessSpawning` adopter must do, proven on the real spawner and
/// the fake alike, so a launcher test that runs on the fake is proving
/// something true of a real process.
@Suite("workers.process.a_missing_program_or_directory_is_refused_by_path")
struct AMissingProgramOrDirectoryIsRefusedByPathTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  let spawner: any ProcessSpawning = ProcessSpawner()

  @Test(arguments: Adopter.allCases)
  func `a program that is not there is refused by path`(adopter: Adopter) async throws {
    let stage = try Stage(adopter, missing: true)
    await #expect(throws: SpawnFailure.noSuchExecutable("/no/such/program")) {
      try await stage.spawner.spawn(stage.spec)
    }
  }

  @Test func `a directory that is not there is refused by path`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let spec = ProcessSpec(
      executable: harness.executable,
      arguments: [],
      environment: [:],
      workingDirectory: "/no/such/dir",
    )
    await #expect(throws: SpawnFailure.noSuchDirectory("/no/such/dir")) {
      try await spawner.spawn(spec)
    }
  }
}

// MARK: - Helpers

private extension AMissingProgramOrDirectoryIsRefusedByPathTests {
  struct Drained {
    var stdout = Data()
    var stderr = Data()
    var ending: ProcessEvent?
    var endingWasLast = true
  }

  struct Stage {
    let spawner: any ProcessSpawning
    let spec: ProcessSpec
    let root: TemporaryRoot?

    init(
      _ adopter: Adopter,
      stdout: String? = nil,
      stderr: String? = nil,
      exit: Int32 = 0,
      lingerSeconds: Int = 0,
      missing: Bool = false,
    ) throws {
      switch adopter {
      case .real:
        let root = try TemporaryRoot()
        self.root = root
        if missing {
          spec = ProcessSpec(executable: "/no/such/program", arguments: [], environment: [:])
        } else {
          let harness = try FakeHarness(
            in: root, stdout: stdout, stderr: stderr, exit: exit, sleepSeconds: lingerSeconds,
          )
          spec = ProcessSpec(
            executable: harness.executable, arguments: [], environment: ["PATH": "/usr/bin:/bin"],
          )
        }
        spawner = ProcessSpawner()
      case .fake:
        root = nil
        spec = ProcessSpec(
          executable: missing ? "/no/such/program" : "/fake",
          arguments: [],
          environment: [:],
        )
        spawner = FakeSpawner(fallback: FakeSpawner.Script(
          stdout: Data((stdout ?? "").utf8),
          stderr: Data((stderr ?? "").utf8),
          ending: .exited(exit),
          lingers: .seconds(lingerSeconds),
          refusal: missing ? .noSuchExecutable("/no/such/program") : nil,
        ))
      }
    }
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

  static func spec(_ harness: FakeHarness, stdin: Data? = Data("in".utf8)) -> ProcessSpec {
    ProcessSpec(
      executable: harness.executable,
      arguments: [],
      environment: ["PATH": "/usr/bin:/bin"],
      stdin: stdin,
    )
  }
}

//: @use-case:end workers.process.a_missing_program_or_directory_is_refused_by_path
