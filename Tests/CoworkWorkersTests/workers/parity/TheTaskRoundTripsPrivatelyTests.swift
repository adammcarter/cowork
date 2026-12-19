import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.parity.the-task-round-trips-privately")
struct TheTaskRoundTripsPrivatelyTests {
  // @use-case:workers.parity.the-task-round-trips-privately#unit-tests.exact-task-survives-disk-and-mutations
  @Test(arguments: ["brief", "line\n秘密", String(
    repeating: "long ",
    count: 4000,
  )])
  func `exact task survives disk and mutations`(task: String) async throws {
    let stage = try ParityStage(events: [.exited(0)])
    _ = try await stage.run(task: task)
    let record = try #require(await stage.records.read(stage.id))
    let encoded = try JSONEncoder().encode(record)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(object["task"] as? String == task)
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    try await store.create(record)
    let recordPath = root.url.appending(path: "dispatches/\(stage.id.value)/record.json")
    let attributes = try FileManager.default.attributesOfItem(atPath: recordPath.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    try await store.continueWith(
      "resume",
      for: stage.id,
    )
    let reread = try #require(await FileRecordStore(root: root.url).read(stage.id))
    let roundTrip = try #require(JSONSerialization.jsonObject(
      with: JSONEncoder().encode(reread),
    ) as? [String: Any])
    #expect(roundTrip["task"] as? String == task)
  }

  // @use-case:end workers.parity.the-task-round-trips-privately#unit-tests.exact-task-survives-disk-and-mutations

  // @use-case:workers.parity.the-task-round-trips-privately#unit-tests.a-historical-record-does-not-invent-a-task
  @Test func `a historical record does not invent a task`() throws {
    let record = Record(
      id: LaunchStage().id,
      backend: "c",
      intent: "title",
      origin: Origin(session: "s"),
      startedAt: Date(),
    )
    let bytes = try JSONEncoder().encode(record)
    let restored = try JSONDecoder().decode(Record.self, from: bytes)
    #expect(restored.task == nil)
    #expect(restored.intent == "title")
  }
  // @use-case:end workers.parity.the-task-round-trips-privately#unit-tests.a-historical-record-does-not-invent-a-task
}
