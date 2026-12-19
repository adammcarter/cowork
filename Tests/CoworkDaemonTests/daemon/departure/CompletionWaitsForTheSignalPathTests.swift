import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.departure.completion-waits-for-the-signal-path", .timeLimit(.minutes(1)))
struct CompletionWaitsForTheSignalPathTests {
  // @use-case:daemon.departure.completion-waits-for-the-signal-path#unit-tests.adopted-group-cleanup-precedes-completion
  @Test func `adopted group cleanup precedes completion`() async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let pid = processes.start()
    let birth = try #require(processes.birth(of: pid))
    let identity = MockHeldProcessIdentity(birth, holdAt: 2)
    var record = RecordStage.record(id)
    record.pid = pid
    record.processStartTime = birth
    record.launchFiles = []
    try await store.create(record)
    let handle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: store,
      output: store,
      observing: processes,
      identifying: identity,
      signalling: processes,
      clock: clock,
      wall: clock,
    )
    await handle.follow()
    let stopping = Task { await handle.cancel() }
    let settled = Task { try await handle.settled() }
    // The worker goes on TERM; the group cleanup after it is what is held.
    await processes.delivered(SIGTERM, to: pid)
    try #require(processes.wasDelivered(SIGTERM, to: pid))
    await identity.held()
    #expect(!processes.isAlive(pid))
    #expect(await store.records.read(id)?.ending?.state == .cancelled)
    #expect(await store.records.read(id)?.completion == nil)
    #expect(await store.output.read(.stdout, of: id).sealed == false)
    await identity.gate.release()
    await stopping.value
    #expect(try await settled.value.state == .cancelled)
    #expect(await store.records.read(id)?.completion != nil)
  }

  // @use-case:end daemon.departure.completion-waits-for-the-signal-path#unit-tests.adopted-group-cleanup-precedes-completion

  // @use-case:daemon.departure.completion-waits-for-the-signal-path#unit-tests.a-refused-decision-does-not-signal-and-its-fault-is-answerable
  @Test func `a refused decision does not signal and its fault is answerable`() async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let pid = processes.start()
    let birth = try #require(processes.birth(of: pid))
    var record = RecordStage.record(id)
    record.pid = pid
    record.processStartTime = birth
    try await store.create(record)
    await store.fail(ending: true)
    let handle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: store,
      output: store,
      observing: processes,
      identifying: processes,
      signalling: processes,
      clock: clock,
      wall: clock,
    )
    let answered = Observed<Bool>()
    let waiting = Task {
      do { _ = try await handle.settled()
        await answered.put(false)
      } catch { await answered.put(true) }
    }
    await handle.cancel()
    await waiting.value
    #expect(await answered.value == true)
    #expect(processes.startTime(of: pid) == birth)
    #expect(!processes.wasDelivered(SIGTERM, to: pid))
    #expect(await store.records.read(id)?.ending == nil)
    #expect(await store.records.read(id)?.completion == nil)
  }
  // @use-case:end daemon.departure.completion-waits-for-the-signal-path#unit-tests.a-refused-decision-does-not-signal-and-its-fault-is-answerable
}
