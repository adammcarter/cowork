import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What is true of the real spawner alone: a script records exactly what it was
/// handed. What every spawner shares is in the contract suite.
@Suite("workers.process.stdin-is-fed-whole-and-closed")
struct StdinIsFedWholeAndClosedTests {
  let spawner: any ProcessSpawning = ProcessSpawner()

  // @use-case:workers.process.stdin-is-fed-whole-and-closed#unit-tests.stdin-suspends-on-a-full-pipe-and-closes-before-settlement
  @Test(arguments: [
    false,
    true,
  ])
  func `stdin suspends on a full pipe and closes before settlement`(stopped: Bool) async throws {
    let root = try TemporaryRoot()
    let release = root.url.appending(path: "release")
    let handle = try await spawner.spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: [
        "-c",
        "exec 3<&0; /bin/sleep 60 <&3 & echo ready; "
          + "while [ ! -e \"$1\" ]; do /bin/sleep 0.01; done",
        "stdin-test",
        release.path,
      ],
      environment: [:],
      stdin: Data(repeating: 120, count: 8 * 1024 * 1024),
    ))
    defer { _ = kill(-handle.pid, SIGKILL) }
    let output = Observed<Bool>()
    let completed = Observed<Bool>()
    let consuming = Task {
      for await event in handle.events {
        if case .output = event {
          await output.put(true)
        }
      }
      await completed.put(true)
    }
    #expect(await eventually { await output.value == true })
    let peer = try #require(Self.pipeInfo(handle.pid, 0)?.pipeinfo.pipe_peerhandle)
    // The whole descriptor table, not the first thousand of it. A runner with
    // more open than this process usually has puts the write end past 1024,
    // and the search then finds nothing and blames the product.
    let table = Int32(getdtablesize())
    let writer = try #require((0 ..< table).first {
      Self.pipeInfo(getpid(), $0)?.pipeinfo.pipe_handle == peer
    }, "no descriptor in 0..<\(table) is the write end of the child's stdin")
    #expect(fcntl(writer, F_GETFL) & O_NONBLOCK != 0, "stdin must never block an executor")
    if stopped {
      await handle.stop(gracePeriod: .zero)
    } else {
      try Data().write(to: release)
    }
    #expect(await eventually { await completed.value == true })
    #expect(
      Self.pipeInfo(getpid(), writer)?.pipeinfo.pipe_handle != peer,
      "settlement must close its stdin writer even while descendants hold the reader",
    )
    _ = kill(-handle.pid, SIGKILL)
    await consuming.value
  }

  // @use-case:end workers.process.stdin-is-fed-whole-and-closed#unit-tests.stdin-suspends-on-a-full-pipe-and-closes-before-settlement

  // @use-case:workers.process.stdin-is-fed-whole-and-closed#unit-tests.no-stdin-means-eof-at-once-a-program-that-reads-it-does-not-hang
  @Test func `no stdin means EOF at once; a program that reads it does not hang`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let handle = try await spawner.spawn(Self.spec(harness, stdin: nil))
    #expect(await drain(handle).ending == .exited(0))
    #expect(try harness.recording().stdin.isEmpty)
  }

  // @use-case:end workers.process.stdin-is-fed-whole-and-closed#unit-tests.no-stdin-means-eof-at-once-a-program-that-reads-it-does-not-hang

  // @use-case:workers.process.stdin-is-fed-whole-and-closed#unit-tests.a-large-stdin-is-delivered-whole-even-to-a-slow-reader
  @Test func `a large stdin is delivered whole even to a slow reader`() async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root)
    let big = Data(repeating: UInt8(ascii: "x"), count: 1 << 20)
    let handle = try await spawner.spawn(Self.spec(harness, stdin: big))
    #expect(await drain(handle).ending == .exited(0))
    #expect(try harness.recording().stdin.count == 1 << 20)
  }
  // @use-case:end workers.process.stdin-is-fed-whole-and-closed#unit-tests.a-large-stdin-is-delivered-whole-even-to-a-slow-reader
}

// MARK: - Helpers

private extension StdinIsFedWholeAndClosedTests {
  static func pipeInfo(_ pid: Int32, _ descriptor: Int32) -> pipe_fdinfo? {
    var info = pipe_fdinfo()
    let size = Int32(MemoryLayout<pipe_fdinfo>.size)
    guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDPIPEINFO, &info, size) == size else {
      return nil
    }
    return info
  }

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
