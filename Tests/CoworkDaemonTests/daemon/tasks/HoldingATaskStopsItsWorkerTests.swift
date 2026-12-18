import CoworkFailures
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Holding a task id is enough to stop the worker it watches (D6): a host that
/// reconnected under a new label still holds the id. Every other cancel keeps
/// asking whether the session owns the work.
@Suite("daemon.tasks.holding-a-task-stops-its-worker")
struct HoldingATaskStopsItsWorkerTests {
  // @use-case:daemon.tasks.holding-a-task-stops-its-worker#unit-tests.another-label-stops-the-task-s-worker
  @Test func `a session of another label stops the worker a task watches`() async throws {
    let stage = try DaemonStage()
    let (running, _) = try await Self.serving(stage)
    let other = try await Self.attached(stage, as: "s_two")

    let stopped = try await Self.asking(.stopTask(request: "s1", task: Self.task), on: other)
    let ended = await eventually { await stage.daemon.attachments.liveCount == 0 }
    let record = try await stage.records.read(DaemonStage.id(1))
    await stage.stop(running)

    guard case let .status(answered) = stopped else {
      Issue.record("the dispatch's record is answered: \(stopped)")
      return
    }
    #expect(answered.id == DaemonStage.id(1))
    #expect(ended, "the worker is no longer held")
    #expect(record?.ending?.state == .cancelled)
  }

  // @use-case:end daemon.tasks.holding-a-task-stops-its-worker#unit-tests.another-label-stops-the-task-s-worker

  // @use-case:daemon.tasks.holding-a-task-stops-its-worker#unit-tests.an-unknown-task-stops-nothing
  @Test func `an unknown or malformed task is refused and stops nothing`() async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)

    let unknown = try await Self.asking(.stopTask(request: "s1", task: Self.task), on: session)
    let malformed = try await Self.asking(.stopTask(request: "s2", task: "no"), on: session)
    let live = await stage.daemon.attachments.liveCount
    await stage.stop(running)

    #expect(Self.refusal(unknown) == "task.unknown")
    #expect(Self.refusal(malformed) == "task.malformed_id")
    #expect(live == 1)
  }

  // @use-case:end daemon.tasks.holding-a-task-stops-its-worker#unit-tests.an-unknown-task-stops-nothing

  // @use-case:daemon.tasks.holding-a-task-stops-its-worker#unit-tests.a-dispatch-cancel-still-needs-the-owner
  @Test func `a dispatch cancel from another label is still refused`() async throws {
    let stage = try DaemonStage()
    let (running, _) = try await Self.serving(stage)
    let other = try await Self.attached(stage, as: "s_two")

    let refused = try await Self.asking(
      .cancelCorrelated(request: "c1", id: DaemonStage.id(1)),
      on: other,
    )
    let live = await stage.daemon.attachments.liveCount
    await stage.stop(running)

    #expect(Self.refusal(refused)?.hasPrefix("cancel.not_owned") == true)
    #expect(live == 1, "the worker keeps running")
  }

  // @use-case:end daemon.tasks.holding-a-task-stops-its-worker#unit-tests.a-dispatch-cancel-still-needs-the-owner

  // @use-case:daemon.tasks.holding-a-task-stops-its-worker#unit-tests.an-ended-dispatch-answers-its-record
  @Test func `a task whose dispatch already ended answers its record`() async throws {
    let stage = try DaemonStage()
    let (running, _) = try await Self.serving(stage)
    let other = try await Self.attached(stage, as: "s_two")
    await stage.finish(0)
    #expect(await eventually {
      await (try? stage.records.read(DaemonStage.id(1)))??.completion != nil
    })

    let stopped = try await Self.asking(.stopTask(request: "s1", task: Self.task), on: other)
    await stage.stop(running)

    guard case let .status(answered) = stopped else {
      Issue.record("an ended dispatch answers its record: \(stopped)")
      return
    }
    #expect(answered.ending?.state != .cancelled, "nothing was stopped")
  }
  // @use-case:end daemon.tasks.holding-a-task-stops-its-worker#unit-tests.an-ended-dispatch-answers-its-record
}

private extension HoldingATaskStopsItsWorkerTests {
  static let task = "Zm9yLXRoZS1ob3N0LXRhc2s"

  /// A daemon serving one session that started one worker; the task is
  /// noted only where the test notes it.
  static func serving(
    _ stage: DaemonStage,
  ) async throws -> (Task<Departure, Never>, MemorySession) {
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    return (running, session)
  }

  /// A second session, of another label, that notes the task: it holds the
  /// task id but not the dispatch.
  static func attached(_ stage: DaemonStage, as label: String) async throws -> MemorySession {
    let session = await stage.attach(stage.hello(session: label, pid: 901))
    #expect(await eventually { await session.greeting != nil })
    _ = try await asking(
      .noteTask(request: "n1", task: task, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )
    return session
  }

  static func asking(_ ask: SessionAsk, on session: MemorySession) async throws -> RegistryResult {
    let request = try #require(RegistryInput.request(ask))
    await session.ask(ask)
    #expect(await eventually { await session.answer(for: request) != nil })
    return try #require(await session.answer(for: request)).result
  }

  static func refusal(_ result: RegistryResult) -> String? {
    guard case let .failed(said) = result else { return nil }
    return said.word.text
  }
}
