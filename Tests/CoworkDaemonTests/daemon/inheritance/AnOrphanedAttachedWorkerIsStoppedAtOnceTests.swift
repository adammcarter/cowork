import CoworkContract
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// An attached worker's stdout is a pipe its daemon read. When that daemon dies
/// nothing reads it any more, so the next daemon stops it at once rather than
/// watching a process whose work can reach nobody.
@Suite("daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once", .timeLimit(.minutes(1)))
struct AnOrphanedAttachedWorkerIsStoppedAtOnceTests {
  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-proven-attached-orphan-is-stopped-and-ends-orphaned
  /// Launched attached, or detached only because that was the configured
  /// default: either way its stdout was a pipe the dead daemon read.
  @Test(arguments: [
    LaunchFacts(backendFingerprint: "cw-fp-test", workers: "attached"),
    LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      attachmentProvenance: .resolvedDefault,
    ),
  ])
  func `a proven piped orphan is stopped at once and ends orphaned with no answer`(
    facts: LaunchFacts,
  ) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let leader = processes.start(ignoresTerm: true)
    let child = processes.start(group: leader, ignoresTerm: true)
    let record = try await leftRunning(stage, attached: leader, processes: processes) { record in
      record.launchFacts = facts
    }
    try await stage.output.append(Data(codexTurn.utf8), to: .stdout, of: record.id)
    let successor = DaemonRig(stage: stage, processes: processes)

    let (running, _) = successor.start()

    // Nobody asked: the TERM comes from the takeover itself.
    await processes.delivered(SIGTERM, to: leader)
    let chosen = try await stage.records.read(record.id)?.ending
    #expect(chosen?.state == .orphaned, "the ending is recorded before any signal")
    #expect(chosen?.reason == "worker.orphaned")
    try #require(await ticking(stage.clock, by: .seconds(1)) {
      await processes.delivered(SIGKILL, to: -leader)
      return !Task.isCancelled
    })
    #expect(!processes.isAlive(leader))
    #expect(!processes.isAlive(child), "the group goes, not only its leader")
    try #require(await stage.completed(1))
    let ending = try #require(try await stage.records.read(record.id)?.ending)
    #expect(ending.state == .orphaned)
    #expect(ending.reason == "worker.orphaned")
    #expect(ending.answer == nil, "a pipe nobody read holds no answer")
    await successor.stop(running)
  }

  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-proven-attached-orphan-is-stopped-and-ends-orphaned

  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.the-grace-before-kill-is-two-seconds-on-the-launchs-clock
  @Test func `the grace before kill is two seconds on the launch's clock`() async throws {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let leader = processes.start(ignoresTerm: true)
    let record = try await leftRunning(stage, attached: leader, processes: processes)
    let handle = adopt(record, pid: leader, stage: stage, processes: processes, clock: clock)

    let orphaning = Task { await handle.orphan() }
    await processes.delivered(SIGTERM, to: leader)
    await clock.parked(atLeast: 1)
    clock.advance(by: .milliseconds(1999))

    #expect(clock.sleeping == 1, "the grace is not over a millisecond early")
    #expect(!processes.wasDelivered(SIGKILL, to: leader))

    clock.advance(by: .milliseconds(1))
    await processes.delivered(SIGKILL, to: -leader)
    await orphaning.value
    let ending = try await handle.settled()

    #expect(processes.wasDelivered(SIGKILL, to: leader))
    #expect(!processes.isAlive(leader))
    #expect(ending.state == .orphaned)
    #expect(ending.reason == "worker.orphaned")
  }

  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.the-grace-before-kill-is-two-seconds-on-the-launchs-clock

  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-pid-gone-when-the-grace-runs-out-gets-no-kill
  @Test func `a pid gone when the grace runs out gets no kill and the group is still cleaned`()
    async throws
  {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let pid = processes.start()
    let record = try await leftRunning(stage, attached: pid, processes: processes)
    let observer = MockHeldExitObserver(processes)
    let handle = adopt(
      record,
      pid: pid,
      stage: stage,
      processes: processes,
      observing: observer,
      clock: clock,
    )

    let orphaning = Task { await handle.orphan() }
    // TERM ends it and the exit is seen, but not handed over before the grace runs out.
    await observer.seen()
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(2))
    await processes.delivered(SIGKILL, to: -pid)
    observer.release()
    await orphaning.value
    let ending = try await handle.settled()

    #expect(!processes.wasDelivered(SIGKILL, to: pid), "ESRCH: no KILL goes to a pid nobody holds")
    #expect(ending.state == .orphaned)
    #expect(try await stage.records.read(record.id)?.completion?.processObserved == true)
  }

  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-pid-gone-when-the-grace-runs-out-gets-no-kill

  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.an-unproven-identity-is-never-signalled
  /// `reused`: another process holds the pid now; otherwise nobody does.
  @Test(arguments: [true, false])
  func `an attached orphan whose identity is not proven is never signalled`(
    reused: Bool,
  ) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let pid = processes.start()
    let record = try await leftRunning(stage, attached: pid, processes: processes) { record in
      if reused {
        record.processStartTime = ProcessStartTime(seconds: 1, microseconds: 2)
      }
    }
    if !reused {
      processes.exit(pid, code: 0)
    }
    let successor = DaemonRig(stage: stage, processes: processes)

    let (running, _) = successor.start()
    try #require(await stage.completed(1))

    #expect(!processes.wasDelivered(SIGTERM, to: pid))
    #expect(!processes.wasDelivered(SIGKILL, to: pid))
    #expect(!processes.wasDelivered(SIGKILL, to: -pid))
    #expect(try await stage.records.read(record.id)?.ending?.state == .lost)
    if reused {
      #expect(processes.isAlive(pid), "a stranger holding the pid is left alone")
    }
    await successor.stop(running)
  }

  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.an-unproven-identity-is-never-signalled

  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-cancellation-chosen-before-the-death-stands
  @Test func `a cancellation chosen before the death stands while the orphan is stopped`()
    async throws
  {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let pid = processes.start()
    let record = try await leftRunning(stage, attached: pid, processes: processes) { record in
      record.ending = Ending(state: .cancelled, at: Date(), reason: "cancelled")
    }
    let successor = DaemonRig(stage: stage, processes: processes)

    let (running, _) = successor.start()
    await processes.delivered(SIGTERM, to: pid)
    try #require(await stage.completed(1))

    #expect(!processes.isAlive(pid))
    #expect(try await stage.records.read(record.id)?.ending?.state == .cancelled)
    await successor.stop(running)
  }

  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-cancellation-chosen-before-the-death-stands

  // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-detached-or-unsaid-worker-is-only-watched
  /// Explicitly detached, so its streams are kernel files a successor reads; or
  /// a record that does not say how it was launched, or with what provenance.
  @Test(arguments: [
    LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      attachmentProvenance: .explicit,
    ),
    LaunchFacts(backendFingerprint: "cw-fp-test", workers: "detached"),
    nil,
  ])
  func `an explicitly detached worker, or one whose record does not say, is only watched`(
    facts: LaunchFacts?,
  ) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let pid = processes.start()
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = processes.birth(of: pid)
    record.launchFiles = []
    record.launchFacts = facts
    try await stage.records.create(record)
    let successor = DaemonRig(stage: stage, processes: processes)

    let (running, _) = successor.start()
    await processes.observing(atLeast: 1)
    #expect(await successor.daemon.attachments.holding(record.id)?.handle != nil)
    #expect(processes.isAlive(pid))
    #expect(!processes.wasDelivered(SIGTERM, to: pid))

    processes.exit(pid, code: 0)
    try #require(await stage.completed(1))
    #expect(try await stage.records.read(record.id)?.ending?.state == .succeeded)
    await successor.stop(running)
  }
  // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#unit-tests.a-detached-or-unsaid-worker-is-only-watched
}

private extension AnOrphanedAttachedWorkerIsStoppedAtOnceTests {
  var codexTurn: String {
    [
      #"{"type":"thread.started","thread_id":"thread-1"}"#,
      #"{"type":"turn.started"}"#,
      #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"391"}}"#,
      #"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#,
    ].joined(separator: "\n") + "\n"
  }

  /// A record a dead daemon left reading running, saying its worker was
  /// attached, with the identity of the live process `pid`.
  func leftRunning(
    _ stage: DaemonStage,
    attached pid: Int32,
    processes: MockProcessTable,
    shaped: (inout Record) -> Void = { _ in },
  ) async throws -> Record {
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = processes.birth(of: pid)
    record.launchFiles = []
    record.outputRule = "stream_json_result"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(backendFingerprint: "cw-fp-test", workers: "attached")
    shaped(&record)
    try await stage.records.create(record)
    return record
  }

  func adopt(
    _ record: Record,
    pid: Int32,
    stage: DaemonStage,
    processes: MockProcessTable,
    observing: (any ProcessObserving)? = nil,
    clock: ManualClock,
  ) -> AdoptedLaunch {
    AdoptedLaunch(
      record: record,
      pid: pid,
      records: stage.records,
      output: stage.output,
      observing: observing ?? processes,
      identifying: processes,
      signalling: processes,
      clock: clock,
      wall: clock,
    )
  }
}
