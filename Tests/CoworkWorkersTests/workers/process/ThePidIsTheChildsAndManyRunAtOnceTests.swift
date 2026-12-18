import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What is true of the real spawner alone: a script records exactly what it was
/// handed. What every spawner shares is in the contract suite.
@Suite("workers.process.the-pid-is-the-childs-and-many-run-at-once")
struct ThePidIsTheChildsAndManyRunAtOnceTests {
  let spawner: any ProcessSpawning = ProcessSpawner()

  // @use-case:workers.process.the-pid-is-the-childs-and-many-run-at-once#unit-tests.the-pid-is-the-child-s-and-is-alive-until-it-exits
  @Test func `the pid is the child's, and is alive until it exits`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root, sleepSeconds: 1)
    let handle = try await spawner.spawn(Self.spec(harness))
    #expect(handle.pid > 0)
    #expect(kill(handle.pid, 0) == 0, "alive")
    _ = await drain(handle)
  }

  // @use-case:end workers.process.the-pid-is-the-childs-and-many-run-at-once#unit-tests.the-pid-is-the-child-s-and-is-alive-until-it-exits

  // @use-case:workers.process.the-pid-is-the-childs-and-many-run-at-once#unit-tests.twenty-processes-at-once-each-get-their-own-bytes
  @Test func `twenty processes at once each get their own bytes`() async throws {
    let root = try TemporaryRoot()
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0 ..< 20 {
        group.addTask {
          let harness = try FakeHarness(in: root, named: "h\(index)", stdout: "n=\(index)")
          let handle = try await spawner.spawn(Self.spec(harness))
          let drained = await drain(handle)
          #expect(drained.stdout == Data("n=\(index)".utf8))
          #expect(drained.ending == .exited(0))
        }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end workers.process.the-pid-is-the-childs-and-many-run-at-once#unit-tests.twenty-processes-at-once-each-get-their-own-bytes
}

// MARK: - Helpers

private extension ThePidIsTheChildsAndManyRunAtOnceTests {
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
