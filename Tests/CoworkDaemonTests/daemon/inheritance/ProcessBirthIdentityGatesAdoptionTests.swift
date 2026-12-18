import CoworkRecords
import CoworkWorkers
import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.process-birth-identity-gates-adoption", .timeLimit(.minutes(1)))
struct ProcessBirthIdentityGatesAdoptionTests {
  // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.a-pid-whose-identity-changes-after-adoption-is-never-signalled
  @Test func `a pid whose identity changes after adoption is never signalled`() async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let pid = processes.start()
    let birth = ProcessStartTime(seconds: 100, microseconds: 1)
    let identity = MockStatedProcessIdentity(birth)
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = birth
    try await stage.records.create(record)
    let rig = DaemonRig(stage: stage, identifying: identity, processes: processes)
    let (task, _) = rig.start()
    await processes.observing(atLeast: 1)

    await identity.change(to: ProcessStartTime(seconds: 200, microseconds: 1))
    await rig.stop(task)

    #expect(processes.isAlive(pid), "a later occupant is not the adopted worker")
    #expect(!processes.wasDelivered(SIGTERM, to: pid))
    #expect(!processes.wasDelivered(SIGKILL, to: pid))
  }

  // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.a-pid-whose-identity-changes-after-adoption-is-never-signalled

  // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.only-proven-process-identities-can-be-observed-and-signalled
  @Test(arguments: ["matching", "mismatched", "unavailable", "legacy"])
  func `only proven process identities can be observed and signalled`(
    _ scenario: String,
  ) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let birth = ProcessStartTime(seconds: 100, microseconds: 123_456)
    let pid = processes.start(birth: birth)
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = scenario == "legacy" ? nil : birth
    try await stage.records.create(record)
    let current = scenario == "unavailable" ? nil : scenario == "mismatched"
      ? ProcessStartTime(seconds: 100, microseconds: 123_457) : birth
    let rig = DaemonRig(
      stage: stage,
      identifying: MockStatedProcessIdentity(current),
      processes: processes,
    )
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    if scenario == "matching" {
      await processes.observing(atLeast: 1)
      #expect(processes.observations == 1)
      #expect(await rig.daemon.attachments.liveCount == 1)
    } else {
      #expect(processes.observations == 0, "unproven pids must never be observed")
      #expect(await rig.daemon.attachments.live(for: "s_one").isEmpty)
      #expect(try await stage.records.read(record.id)?.ending?.state == .lost)
      #expect(try await stage.records.read(record.id)?.completion?.processObserved == false)
      #expect(await stage.output.read(.stdout, of: record.id).sealed)
      if case let .serving(notes, _) = await session.greeting {
        #expect(notes.contains { $0.contains(record.id.value) && $0.contains("unproven") })
      }
    }
    let stopping = Task { await rig.stop(task) }
    if scenario == "matching" {
      await processes.delivered(SIGTERM, to: pid)
      try #require(processes.wasDelivered(SIGTERM, to: pid))
    }
    await stopping.value
    #expect(processes.isAlive(pid) == (scenario != "matching"))
    #expect(processes.wasDelivered(SIGTERM, to: pid) == (scenario == "matching"))
  }
  // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.only-proven-process-identities-can-be-observed-and-signalled
}
