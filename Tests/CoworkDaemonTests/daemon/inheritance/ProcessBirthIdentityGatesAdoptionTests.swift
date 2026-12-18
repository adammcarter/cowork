import CoworkRecords
import CoworkWorkers
import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.process-birth-identity-gates-adoption")
struct ProcessBirthIdentityGatesAdoptionTests {
  // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.a-pid-whose-identity-changes-after-adoption-is-never-signalled
  @Test func `a pid whose identity changes after adoption is never signalled`() async throws {
    let stage = try DaemonStage()
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let birth = ProcessStartTime(seconds: 100, microseconds: 1)
    let identity = MockStatedProcessIdentity(birth)
    var record = stage.leftRunning(1)
    record.pid = process.pid
    record.processStartTime = birth
    try await stage.records.create(record)
    let observer = RecordingObservation()
    let rig = DaemonRig(stage: stage, identifying: identity, observing: observer)
    let (task, _) = rig.start()
    #expect(await eventually { await observer.pids == [process.pid] })
    await identity.change(to: ProcessStartTime(seconds: 200, microseconds: 1))
    await rig.stop(task)
    #expect(kill(process.pid, 0) == 0, "a later occupant is not the adopted worker")
    await process.stop(gracePeriod: .zero)
  }

  // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.a-pid-whose-identity-changes-after-adoption-is-never-signalled

  // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.only-proven-process-identities-can-be-observed-and-signalled
  @Test(arguments: ["matching", "mismatched", "unavailable", "legacy"])
  func `only proven process identities can be observed and signalled`(
    _ scenario: String,
  ) async throws {
    let stage = try DaemonStage()
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let birth = ProcessStartTime(seconds: 100, microseconds: 123_456)
    var record = stage.leftRunning(1)
    record.pid = process.pid
    record.processStartTime = scenario == "legacy" ? nil : birth
    try await stage.records.create(record)
    let current = scenario == "unavailable" ? nil : scenario == "mismatched"
      ? ProcessStartTime(seconds: 100, microseconds: 123_457) : birth
    let observer = RecordingObservation()
    let rig = DaemonRig(
      stage: stage, identifying: MockStatedProcessIdentity(current), observing: observer,
    )
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    if scenario == "matching" {
      #expect(await eventually { await observer.pids == [process.pid] })
      #expect(await rig.daemon.attachments.liveCount == 1)
    } else {
      #expect(await observer.pids.isEmpty, "unproven pids must never be observed")
      #expect(await rig.daemon.attachments.live(for: "s_one").isEmpty)
      #expect(try await stage.records.read(record.id)?.ending?.state == .lost)
      #expect(try await stage.records.read(record.id)?.completion?.processObserved == false)
      #expect(await stage.output.read(.stdout, of: record.id).sealed)
      if case let .serving(notes, _) = await session.greeting {
        #expect(notes.contains { $0.contains(record.id.value) && $0.contains("unproven") })
      }
    }
    await rig.stop(task)
    #expect((kill(process.pid, 0) == 0) == (scenario != "matching"))
    await process.stop(gracePeriod: .zero)
  }
  // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.only-proven-process-identities-can-be-observed-and-signalled
}
