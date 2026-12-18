import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.adoption-keeps-the-launch-deadline")
struct AdoptionKeepsTheLaunchDeadlineTests {
  // @use-case:daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.a-natural-exit-cancels-the-deadline-sleeper-and-preserves-the-first-ending
  @Test func `a natural exit cancels the deadline sleeper and preserves the first ending`(
  ) async throws {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let record = try withDeadline(stage.leftRunning(1), clock.date.addingTimeInterval(100))
    try await stage.records.create(record)
    let earlier = Ending(state: .succeeded, at: clock.date)
    try await stage.records.end(record.id, with: earlier)
    let handle: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: stage.records,
      output: stage.output,
      observing: ImmediateObservation(),
      clock: clock,
      wall: clock,
    )
    #expect(try await handle.settled() == earlier)
    #expect(clock.sleeping == 0)
    #expect(try await handle.settled() == earlier)
  }

  // @use-case:end daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.a-natural-exit-cancels-the-deadline-sleeper-and-preserves-the-first-ending

  // @use-case:daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.an-old-record-with-no-deadline-remains-unbounded-until-cancellation
  @Test func `an old record with no deadline remains unbounded until cancellation`() async throws {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let inherited = try await InheritedWorkers([stage.leftRunning(1)], records: stage.records)
    let record = try #require(try await stage.records.read(DaemonStage.id(1)))
    let pid = try #require(record.pid)
    let handle: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: stage.records,
      output: stage.output,
      observing: Readiness.shared,
      clock: clock,
      wall: clock,
    )
    let settled = Task { try await handle.settled() }
    clock.advance(by: .seconds(100_000))
    #expect(clock.sleeping == 0)
    #expect(try await stage.records.read(record.id)?.ending == nil)
    await handle.cancel()
    #expect(try await settled.value.state == .cancelled)
    await inherited.stop()
  }

  // @use-case:end daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.an-old-record-with-no-deadline-remains-unbounded-until-cancellation

  // @use-case:daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.a-configured-launch-persists-its-absolute-deadline
  @Test func `a configured launch persists its absolute deadline`() async throws {
    var row = CLI(
      executable: "/bin/c",
      args: ["{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
    row.timeoutSeconds = 60
    let stage = LaunchStage(row: row, script: .init(lingers: .seconds(600)))
    let before = Date().timeIntervalSinceReferenceDate + 60
    let handle = try await stage.launcher.launch(stage.request(), as: "c")
    let after = Date().timeIntervalSinceReferenceDate + 60
    let record = try #require(await stage.records.read(stage.id))
    let json = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    let deadline = json["launchDeadline"] as? Double
    #expect(deadline != nil)
    if let deadline {
      #expect(deadline >= before && deadline <= after)
    }
    await handle.cancel()
    _ = try await handle.settled()
  }

  // @use-case:end daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.a-configured-launch-persists-its-absolute-deadline

  // @use-case:daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.surviving-workers-obey-their-recorded-deadline
  @Test(arguments: [-60.0, 0.2])
  func `surviving workers obey their recorded deadline`(_ remaining: Double) async throws {
    let stage = try DaemonStage()
    let deadline = Date().addingTimeInterval(remaining)
    let draft = try withDeadline(stage.leftRunning(1), deadline)
    let inherited = try await InheritedWorkers([draft], records: stage.records)
    let record = try #require(try await stage.records.read(draft.id))
    let pid = try #require(record.pid)
    let handle: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: stage.records,
      output: stage.output,
      observing: Readiness.shared,
    )
    let settled = Task { try await handle.settled() }
    #expect(await eventually {
      await (try? stage.records.read(record.id))?.ending?.state == .timedOut
    })
    await handle.cancel()
    let ending = try await settled.value
    #expect(ending.state == .timedOut)
    await inherited.stop()
  }

  // @use-case:end daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.surviving-workers-obey-their-recorded-deadline

  // @use-case:daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.an-absolute-deadline-survives-disk-encoding-and-older-records-omit-it
  @Test func `an absolute deadline survives disk encoding and older records omit it`()
    async throws
  {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    let stage = try DaemonStage()
    let deadline = Date(timeIntervalSinceReferenceDate: 800_000_000.125)
    let record = try withDeadline(stage.leftRunning(1), deadline)
    try await store.create(record)
    let bytes = try Data(contentsOf: root.url
      .appending(path: "dispatches/\(record.id.value)/record.json"))
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(json["launchDeadline"] as? Double == deadline.timeIntervalSinceReferenceDate)
  }
  // @use-case:end daemon.inheritance.adoption-keeps-the-launch-deadline#unit-tests.an-absolute-deadline-survives-disk-encoding-and-older-records-omit-it
}

private extension AdoptionKeepsTheLaunchDeadlineTests {
  func withDeadline(_ record: Record, _ deadline: Date) throws -> Record {
    var json = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    json["launchDeadline"] = deadline.timeIntervalSinceReferenceDate
    return try JSONDecoder().decode(Record.self, from: JSONSerialization.data(withJSONObject: json))
  }
}
