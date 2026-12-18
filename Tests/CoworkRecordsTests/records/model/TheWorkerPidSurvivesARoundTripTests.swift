import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("records.model.the-worker-pid-survives-a-round-trip")
struct TheWorkerPidSurvivesARoundTripTests {
  // @use-case:records.model.the-worker-pid-survives-a-round-trip#unit-tests.a-refused-pid-write-stops-the-already-spawned-process
  @Test func `a refused pid write stops the already spawned process`() async throws {
    let stage = LaunchStage(script: .init(lingers: .seconds(600)))
    let launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(),
      records: MockRefusingProcessRecords(records: stage.records),
      output: stage.output,
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      files: stage.files,
    )
    do {
      let handle = try await launcher.launch(stage.request(), as: "c")
      Issue.record("pid persistence must refuse launch")
      await handle.cancel()
    } catch {
      #expect("\(error)".contains("pid persistence refused"))
    }
    let process = try #require(await stage.spawner.handles.first)
    #expect(process.stopped)
    #expect(await stage.records.read(stage.id)?.ending != nil)
  }

  // @use-case:end records.model.the-worker-pid-survives-a-round-trip#unit-tests.a-refused-pid-write-stops-the-already-spawned-process

  // @use-case:records.model.the-worker-pid-survives-a-round-trip#unit-tests.launch-persists-the-worker-pid-rather-than-its-session-pid
  @Test func `launch persists the worker pid rather than its session pid`() async throws {
    let birth = ProcessStartTime(seconds: 1_700_000_000, microseconds: 999_999)
    let identity = MockStatedProcessIdentity(birth)
    let stage = LaunchStage(script: .init(lingers: .seconds(600)), identifying: identity)
    let handle = try await stage.launch()
    let record = try #require(await stage.records.read(stage.id))
    let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record))
      as? [String: Any])
    let process = try #require(await stage.spawner.handles.first)
    #expect(json["pid"] as? Int32 == process.pid)
    #expect(record.processStartTime == birth)
    #expect(await identity.pids == [process.pid])
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    try await store.create(record)
    try await store.continueWith("resume", for: record.id)
    try await store.end(record.id, with: Ending(state: .cancelled, at: Date()))
    let reloaded = try #require(try await store.read(record.id))
    let persisted = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(reloaded))
      as? [String: Any])
    #expect(persisted["pid"] as? Int32 == process.pid)
    #expect(reloaded.processStartTime == birth)
    await handle.cancel()
  }

  // @use-case:end records.model.the-worker-pid-survives-a-round-trip#unit-tests.launch-persists-the-worker-pid-rather-than-its-session-pid

  // @use-case:records.model.the-worker-pid-survives-a-round-trip#unit-tests.the-file-store-persists-pid-and-birth-together-and-legacy-pid-remains-unproven
  @Test func `the file store persists pid and birth together and legacy pid remains unproven`(
  ) async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    let stage = LaunchStage()
    let birth = ProcessStartTime(seconds: 1_700_000_000, microseconds: 1)
    let record = Record(
      id: stage.id,
      backend: "c",
      intent: "identity",
      origin: Origin(session: "s"),
      startedAt: Date(),
      pid: 123,
    )
    let legacy = try JSONDecoder().decode(Record.self, from: JSONEncoder().encode(record))
    #expect(legacy.processStartTime == nil)
    try await store.create(record)
    try await store.recordProcess(456, startedAt: birth, for: record.id)
    let read = try #require(try await store.read(record.id))
    #expect(read.pid == 456)
    #expect(read.processStartTime == birth)
  }

  // @use-case:end records.model.the-worker-pid-survives-a-round-trip#unit-tests.the-file-store-persists-pid-and-birth-together-and-legacy-pid-remains-unproven

  // @use-case:records.model.the-worker-pid-survives-a-round-trip#unit-tests.kernel-birth-readings-are-stable-for-a-live-child-and-absent-for-an-invalid-pid
  @Test func `kernel birth readings are stable for a live child and absent for an invalid pid`(
  ) async throws {
    let child = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let identity = SystemProcessIdentity()
    let birth = try #require(identity.startTime(of: child.pid))
    #expect(identity.startTime(of: child.pid) == birth)
    #expect(birth.seconds > 0)
    #expect(birth.microseconds < 1_000_000)
    #expect(identity.startTime(of: -1) == nil)
    await child.stop(gracePeriod: .zero)
  }

  // @use-case:end records.model.the-worker-pid-survives-a-round-trip#unit-tests.kernel-birth-readings-are-stable-for-a-live-child-and-absent-for-an-invalid-pid

  // @use-case:records.model.the-worker-pid-survives-a-round-trip#unit-tests.a-legacy-record-without-pid-still-decodes
  @Test func `a legacy record without pid still decodes`() throws {
    let record = Record(
      id: DaemonStage.id(1),
      backend: "c",
      intent: "legacy",
      origin: Origin(session: "old"),
      startedAt: Date(timeIntervalSince1970: 0),
    )
    let decoded = try JSONDecoder().decode(Record.self, from: JSONEncoder().encode(record))
    #expect(decoded == record)
  }
  // @use-case:end records.model.the-worker-pid-survives-a-round-trip#unit-tests.a-legacy-record-without-pid-still-decodes
}
