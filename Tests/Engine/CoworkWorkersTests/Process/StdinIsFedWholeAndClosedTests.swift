//: @use-case:workers.process.stdin_is_fed_whole_and_closed
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What is true of the real spawner alone: a script records exactly what it was
/// handed. What every spawner shares is in the contract suite.
@Suite("workers.process.stdin_is_fed_whole_and_closed")
struct StdinIsFedWholeAndClosedTests {
  let spawner: any ProcessSpawning = ProcessSpawner()

  @Test func `no stdin means EOF at once; a program that reads it does not hang`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let handle = try await spawner.spawn(Self.spec(harness, stdin: nil))
    #expect(await drain(handle).ending == .exited(0))
    #expect(try harness.recording().stdin.isEmpty)
  }

  @Test func `a large stdin is delivered whole even to a slow reader`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let big = Data(repeating: UInt8(ascii: "x"), count: 1 << 20)
    let handle = try await spawner.spawn(Self.spec(harness, stdin: big))
    #expect(await drain(handle).ending == .exited(0))
    #expect(try harness.recording().stdin.count == 1 << 20)
  }
}

// MARK: - Helpers

private extension StdinIsFedWholeAndClosedTests {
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
      case .exited, .signalled:
        drained.ending = event
      }
    }
    return drained
  }
}

//: @use-case:end workers.process.stdin_is_fed_whole_and_closed
