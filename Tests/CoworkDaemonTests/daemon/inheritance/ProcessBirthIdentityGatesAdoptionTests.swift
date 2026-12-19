import CoworkContract
import CoworkFiles
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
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

  // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.a-lost-worker-keeps-what-its-kept-stream-says
  @Test
  func `a worker lost while no daemon existed keeps what its kept stream says`() async throws {
    let store = MockHeldStorage()
    var record = try DaemonStage().leftRunning(1)
    record.outputRule = "stream_json_result"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      backendSnapshot: BackendSnapshot(fields: [
        BackendField(name: "continuation_field", value: "thread_id"),
      ]),
    )
    try await store.create(record)
    try await store.append(Data(Self.lostTurn.utf8), to: .stdout, of: record.id)
    let handle = LostLaunch(
      record: record,
      records: store,
      output: store,
      sealSecrets: [Self.secret],
      provenGone: true,
    )

    let ending = try await handle.settled()

    #expect(ending.state == .lost)
    #expect(ending.exitStatus == nil)
    #expect(ending.reason?.contains("cannot be verified") == true)
    #expect(ending.answer == "391 [cowork-redacted-credential]")
    let kept = await store.read(record.id)
    #expect(kept?.continuation == "thread-1")
    #expect(kept?.conversation?.messages.map(\.kind) == [.denied])
  }

  // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.a-lost-worker-keeps-what-its-kept-stream-says

  // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.only-a-worker-proven-gone-is-judged
  @Test(arguments: [
    ("absent", true), ("reused", true), ("legacy-absent", true),
    ("unavailable", false), ("legacy-present", false), ("no-pid", false),
  ])
  func `only a lost worker proven gone has its kept stream judged`(
    _ scenario: String,
    judged: Bool,
  ) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    if scenario == "reused" {
      processes.start(pid: Self.pid, birth: ProcessStartTime(seconds: 200, microseconds: 1))
    }
    if scenario == "unavailable" || scenario == "legacy-present" {
      processes.start(pid: Self.pid, birth: Self.birth)
    }
    var record = Self.lostRecord(stage)
    record.pid = scenario == "no-pid" ? nil : Self.pid
    record.processStartTime = scenario.hasPrefix("legacy") ? nil : Self.birth
    try await stage.records.create(record)
    try await stage.output.append(Data(Self.lostTurn.utf8), to: .stdout, of: record.id)
    let identifying: any ProcessIdentifying = scenario == "unavailable"
      ? MockStatedProcessIdentity(nil) : processes
    let rig = DaemonRig(stage: stage, identifying: identifying, processes: processes)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()

    let kept = try await stage.records.read(record.id)

    #expect(kept?.ending?.state == .lost)
    if judged {
      #expect(kept?.ending?.answer?.hasPrefix("391") == true)
      #expect(kept?.continuation == "thread-1")
    } else {
      #expect(kept?.ending?.answer == nil)
      #expect(kept?.continuation == nil)
    }
    await rig.stop(task)
  }

  // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#unit-tests.only-a-worker-proven-gone-is-judged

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

private extension ProcessBirthIdentityGatesAdoptionTests {
  static let secret = "sk-lost-credential-0123456789"
  static let pid: Int32 = 4242
  static let birth = ProcessStartTime(seconds: 100, microseconds: 123_456)

  /// A detached codex worker left running by a daemon that is gone.
  static func lostRecord(_ stage: DaemonStage) -> Record {
    var record = stage.leftRunning(1)
    record.outputRule = "stream_json_result"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      backendSnapshot: BackendSnapshot(fields: [
        BackendField(name: "continuation_field", value: "thread_id"),
      ]),
    )
    return record
  }

  /// A codex turn with one declined command, ending in an answer that quotes a credential.
  static var lostTurn: String {
    [
      #"{"type":"thread.started","thread_id":"thread-1"}"#,
      #"{"type":"turn.started"}"#,
      #"{"type":"item.completed","item":{"id":"item_2","type":"command_execution","#
        + #""status":"declined","command":"echo hello","#
        + #""aggregated_output":"approval policy disallowed sandbox approval prompt","#
        + #""exit_code":-1}}"#,
      #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"391 "#
        + secret + #""}}"#,
      #"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#,
    ].joined(separator: "\n") + "\n"
  }
}
