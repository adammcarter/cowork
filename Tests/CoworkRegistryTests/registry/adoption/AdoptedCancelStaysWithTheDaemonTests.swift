import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("registry.adoption.adopted-cancel-stays-with-the-daemon", .timeLimit(.minutes(1)))
struct AdoptedCancelStaysWithTheDaemonTests {
  // @use-case:registry.adoption.adopted-cancel-stays-with-the-daemon#unit-tests.reconnect-and-cancel
  @Test(arguments: [
    0,
    1,
    3,
  ]) func `reconnect and cancel`(count: Int) async throws {
    try await proveCancellation(count)
  }

  // @use-case:end registry.adoption.adopted-cancel-stays-with-the-daemon#unit-tests.reconnect-and-cancel

  // @use-case:registry.adoption.adopted-cancel-stays-with-the-daemon#unit-tests.unproven-identity-answers-lost
  @Test func `unproven identity answers lost`() async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    let record = stage.leftRunning(1)
    try await stage.records.create(record)
    let rig = DaemonRig(
      stage: stage,
      identifying: MockStatedProcessIdentity(nil),
      processes: processes,
    )
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await session.until { $0.greeting != nil })
    if case let .serving(notes, resuming) = await session.greeting {
      let view = try await ledger(records: stage.records).adoption(
        session: "s_one", resuming: resuming, notes: notes,
      )
      #expect(view.reportedResuming?.isEmpty == true)
      #expect(view.ledger.records.first?.ending?.state == .lost)
      #expect(view.ledger.records.first?.completion?.processObserved == false)
      #expect(view.daemonNotes.contains { $0.contains(record.id.value) && $0.contains("unproven") })
      let waiting: any Waiting = Waits(records: stage.records)
      let result = await waiting.wait(for: record.id, bound: .zero)
      if case let .ended(ending) = result {
        #expect(ending.state == .lost)
      } else {
        Issue.record("lost adoption must have durable completion")
      }
    } else {
      Issue.record("session was not served")
    }
    await session.ask(.cancel(record.id))
    await session.hangUp()
    await rig.stop(task)
  }

  // @use-case:end registry.adoption.adopted-cancel-stays-with-the-daemon#unit-tests.unproven-identity-answers-lost

  // @use-case:registry.adoption.adopted-cancel-stays-with-the-daemon#unit-tests.cancel-many
  @Test(.soak) func `cancel many`() async throws {
    try await proveCancellation(12)
  }
  // @use-case:end registry.adoption.adopted-cancel-stays-with-the-daemon#unit-tests.cancel-many
}

private extension AdoptedCancelStaysWithTheDaemonTests {
  func proveCancellation(_ count: Int) async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    let drafts = (0 ..< count).map { stage.leftRunning($0 + 1) }
    let workers = try await MockInheritedWorkers(
      drafts,
      records: stage.records,
      processes: processes,
    )
    let rig = DaemonRig(stage: stage, processes: processes)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await session.until { $0.greeting != nil })
    if case let .serving(notes, resuming) = await session.greeting {
      let view = try await ledger(records: stage.records).adoption(
        session: "s_one", resuming: resuming, notes: notes,
      )
      #expect(view.reportedResuming == drafts.map(\.id))
      #expect(view.ledger.records.map(\.id) == drafts.map(\.id))
    } else {
      Issue.record("session was not served")
    }
    await session.hangUp()
    let reconnected = await rig.attach()
    #expect(await reconnected.until { $0.greeting != nil })
    let stranger = MemorySession(saying: stage.hello(session: "other"))
    await rig.acceptor.hand(stranger)
    #expect(await stranger.until { $0.greeting != nil })
    for draft in drafts {
      await stranger.ask(.cancel(draft.id))
    }
    await stranger.hangUp()
    #expect(await stranger.until { $0.closes > 0 })
    #expect(await rig.daemon.attachments.liveCount == count)
    for draft in drafts {
      #expect(try await stage.records.read(draft.id)?.ending == nil)
      await reconnected.ask(.cancel(draft.id))
      await reconnected.ask(.cancel(draft.id))
    }
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await rig.held.until { await rig.daemon.attachments.liveCount == 0 }
    })
    let view = try await ledger(records: stage.records).adoption(session: "s_one")
    #expect(view.ledger.records.count == count)
    for record in view.ledger.records {
      #expect(record.ending?.state == .cancelled)
      #expect(record.completion?.processObserved == true)
    }
    await reconnected.hangUp()
    await rig.stop(task)
    workers.stop()
  }
}
