import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.departure.completion-waits-for-the-signal-path")
struct CompletionWaitsForTheSignalPathTests {
  // @use-case:daemon.departure.completion-waits-for-the-signal-path#unit-tests.adopted-group-cleanup-precedes-completion
  @Test func `adopted group cleanup precedes completion`() async throws {
    let store = MockHeldStorage()
    let id = WaitStage.mint()
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let birth = try #require(SystemProcessIdentity().startTime(of: process.pid))
    let identity = MockHeldProcessIdentity(birth, holdAt: 2)
    var record = WaitStage.record(id)
    record.pid = process.pid
    record.processStartTime = birth
    record.launchFiles = []
    try await store.create(record)
    let handle = AdoptedLaunch(
      record: record,
      pid: process.pid,
      records: store,
      output: store,
      observing: Readiness.shared,
      identifying: identity,
    )
    await handle.follow()
    let stopping = Task { await handle.cancel() }
    let settled = Task { try await handle.settled() }
    #expect(await eventually(within: .seconds(30)) { await identity.gate.entered })
    #expect(await store.records.read(id)?.ending?.state == .cancelled)
    #expect(await store.records.read(id)?.completion == nil)
    #expect(await store.output.read(.stdout, of: id).sealed == false)
    await identity.gate.release()
    await stopping.value
    #expect(try await settled.value.state == .cancelled)
    #expect(await store.records.read(id)?.completion != nil)
    await process.stop(gracePeriod: .zero)
  }

  // @use-case:end daemon.departure.completion-waits-for-the-signal-path#unit-tests.adopted-group-cleanup-precedes-completion

  // @use-case:daemon.departure.completion-waits-for-the-signal-path#unit-tests.a-refused-decision-does-not-signal-and-its-fault-is-answerable
  @Test func `a refused decision does not signal and its fault is answerable`() async throws {
    let store = MockHeldStorage()
    let id = WaitStage.mint()
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let birth = try #require(SystemProcessIdentity().startTime(of: process.pid))
    var record = WaitStage.record(id)
    record.pid = process.pid
    record.processStartTime = birth
    try await store.create(record)
    await store.fail(ending: true)
    let handle = AdoptedLaunch(
      record: record,
      pid: process.pid,
      records: store,
      output: store,
      observing: Readiness.shared,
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
    #expect(SystemProcessIdentity().startTime(of: process.pid) == birth)
    #expect(await store.records.read(id)?.ending == nil)
    #expect(await store.records.read(id)?.completion == nil)
    await process.stop(gracePeriod: .zero)
  }
  // @use-case:end daemon.departure.completion-waits-for-the-signal-path#unit-tests.a-refused-decision-does-not-signal-and-its-fault-is-answerable
}
