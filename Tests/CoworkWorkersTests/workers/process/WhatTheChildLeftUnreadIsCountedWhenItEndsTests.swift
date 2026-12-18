import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Whether a child took its launch task is read from what it left unread when
/// it ended, not from whether cowork's write finished: a pipe buffer swallows a
/// small task whole whether or not anybody reads it. The pipes and the task
/// file are real and in-process, the test stands as the child, and its exit is
/// the test's to say; nothing here starts a process or waits on a clock.
@Suite(
  "workers.process.what-the-child-left-unread-is-counted-when-it-ends",
  .timeLimit(.minutes(1)),
)
struct WhatTheChildLeftUnreadIsCountedWhenItEndsTests {
  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-task-nobody-read-is-not-taken-whatever-its-size
  @Test(arguments: [1, 5, 60000])
  func `a task nobody read is not taken, whatever its size`(size: Int) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(stdin: Self.task(size))

    await Self.exit(run)

    #expect(await !run.input.taskWasTaken())
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-task-nobody-read-is-not-taken-whatever-its-size

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-task-read-in-part-is-not-taken
  @Test func `a task read in part is not taken`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(stdin: Self.task(10))

    let read = try await run.readStdin(count: 4)
    await Self.exit(run)

    #expect(read == Self.task(4))
    #expect(await !run.input.taskWasTaken())
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-task-read-in-part-is-not-taken

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-task-read-whole-is-taken
  @Test(arguments: [1, 5, 60000])
  func `a task read whole is taken`(size: Int) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(stdin: Self.task(size))

    let read = try await run.readStdin(count: size)
    await Self.exit(run)

    #expect(read == Self.task(size))
    #expect(await run.input.taskWasTaken())
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-task-read-whole-is-taken

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.only-the-tasks-own-bytes-are-judged
  @Test(arguments: [
    true,
    false,
  ])
  func `only the task's own bytes are judged, not a frame written after it`(
    taskRead: Bool,
  ) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(
      stdin: Self.task(10),
      keepOpen: true,
    )
    if taskRead {
      _ = try await run.readStdin(count: 10)
    }

    try await run.input.write(Data("{\"later\":true}\n".utf8))
    await Self.exit(run)

    #expect(await run.input.taskWasTaken() == taskRead)
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.only-the-tasks-own-bytes-are-judged

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-child-that-closed-its-stdin-after-its-task-refuses-the-next-frame
  @Test func `a frame to a child that read its task and closed its stdin fails at once`(
  ) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(
      stdin: Self.task(10),
      keepOpen: true,
    )
    _ = try await run.readStdin(count: 10)

    try run.stdin.fileHandleForReading.close()

    await #expect(throws: InputFailure.failed) {
      try await run.input.write(Data("{\"reply\":true}\n".utf8))
    }
    await Self.exit(run)
    #expect(await run.input.taskWasTaken())
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-child-that-closed-its-stdin-after-its-task-refuses-the-next-frame

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.closing-stdin-early-does-not-take-the-count
  @Test func `a task read after cowork closed its side is taken`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(
      stdin: Self.task(10),
      keepOpen: true,
    )

    await run.input.close()
    let read = try await run.readStdin(count: 10)
    await Self.exit(run)

    #expect(read == Self.task(10))
    #expect(await run.input.taskWasTaken())
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.closing-stdin-early-does-not-take-the-count

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-detached-task-is-judged-by-the-shared-offset
  @Test(arguments: [
    (0, Int?(10)),
    (4, 6),
    (10, 0),
  ])
  func `a detached task file is judged by the offset it shares with the child`(
    read: Int,
    left: Int?,
  ) async throws {
    let root = try TemporaryRoot()
    let url = root.url.appendingPathComponent("detached-task")
    try Self.task(10).write(to: url)
    let child = try FileHandle(forReadingFrom: url)
    defer { try? child.close() }
    let backlog = try FileBacklog(child)

    _ = try child.read(upToCount: read)

    #expect(await backlog.release() == left)
    #expect(await backlog.unreadBytes() == left)
  }
  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.a-detached-task-is-judged-by-the-shared-offset
}

private extension WhatTheChildLeftUnreadIsCountedWhenItEndsTests {
  /// A task of `size` bytes, every byte telling where it sits.
  static func task(_ size: Int) -> Data {
    Data((0 ..< size).map { UInt8(97 + $0 % 26) })
  }

  /// The child exits, closing its output, and the run settles as a natural
  /// exit does, letting go of stdin on the way.
  static func exit(_ run: PipedRun) async {
    try? run.closeOutput()
    await run.drains.finish(
      with: .exited(0),
      group: 0,
    )
    await run.drains.settled()
  }
}
