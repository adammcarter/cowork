import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A daemon that has just taken the lock knows nothing else is serving this
/// root, which makes every record still reading running the work of a cowork
/// that is gone — and this one's to finish.
@Suite(
  "daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches",
  .timeLimit(.minutes(1)),
)
struct APreviousDaemonsWorkersAreAdoptedBeforeAnySessionAttachesTests {
  // @use-case:daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.everything-left-running-is-adopted-filed-under-the-session-that-started-it
  @Test func `everything left running is adopted, filed under the session that started it`()
    async throws
  {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      (1 ... 3).map { stage.leftRunning($0, session: "s_one") } + [stage.leftRunning(
        4,
        session: "s_other",
      )],
      records: stage.records,
      processes: processes,
    )

    let running = stage.start()
    await stage.journal.reached("accept")
    #expect(await stage.daemon.attachments.liveCount == 4)

    #expect(await stage.daemon.attachments.live(for: "s_one").count == 3)
    #expect(await stage.daemon.attachments.live(for: "s_other") == [DaemonStage.id(4)])
    await stage.stop(running)
  }

  // @use-case:end daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.everything-left-running-is-adopted-filed-under-the-session-that-started-it

  // @use-case:daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.adoption-is-finished-before-the-way-in-is-even-asked-for
  @Test func `adoption is finished before the way in is even asked for`() async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: "s_one"))
    await session.greeted()

    #expect(await stage.journal.before("list", "accept"))
    // The session is TOLD about it, which it could not be if the daemon had
    // adopted after admitting.
    #expect(await session.greeting == .serving(notes: [], resuming: [DaemonStage.id(1)]))
    await stage.stop(running)
  }

  // @use-case:end daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.adoption-is-finished-before-the-way-in-is-even-asked-for

  // @use-case:daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.records-with-durable-completion-are-not-adopted
  @Test func `records with durable completion are not adopted`() async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    try await stage.records.create(stage.leftRunning(2))
    try await stage.records.end(
      DaemonStage.id(2), with: Ending(state: .succeeded, at: Date(), exitStatus: 0),
    )

    try await stage.records.complete(
      DaemonStage.id(2),
      with: Completion(at: Date(), processObserved: true),
    )
    let running = stage.start()
    await stage.journal.reached("accept")
    #expect(await stage.daemon.attachments.liveCount == 1)

    #expect(await stage.daemon.attachments.live(for: "s_one") == [DaemonStage.id(1)])
    await stage.stop(running)
  }

  // @use-case:end daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.records-with-durable-completion-are-not-adopted

  // @use-case:daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.nothing-left-behind-is-nothing-adopted
  @Test func `nothing left behind is nothing adopted`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    #expect(await stage.daemon.attachments.liveCount == 0)
    #expect(await session.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }

  // @use-case:end daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.nothing-left-behind-is-nothing-adopted

  // @use-case:daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.fifty-unproven-legacy-records-are-fifty-reconciled
  @Test func `fifty unproven legacy records are fifty reconciled`() async throws {
    let stage = try DaemonStage()
    for number in 1 ... 50 {
      try await stage.records.create(stage.leftRunning(number))
    }

    let running = stage.start()
    await stage.journal.reached("accept")
    #expect(try await stage.records.uncompleted().isEmpty)
    #expect(try await stage.records.list().count == 50)
    #expect(try await stage.records.list().allSatisfy { $0.completion?.processObserved == false })
    #expect(await stage.daemon.attachments.live(for: "s_one").isEmpty)
    await stage.stop(running)
  }
  // @use-case:end daemon.inheritance.a-previous-daemons-workers-are-adopted-before-any-session-attaches#unit-tests.fifty-unproven-legacy-records-are-fifty-reconciled
}
