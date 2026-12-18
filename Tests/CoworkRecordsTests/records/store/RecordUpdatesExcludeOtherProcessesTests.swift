import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("records.store.record-updates-exclude-other-processes", .timeLimit(.minutes(1)))
struct RecordUpdatesExcludeOtherProcessesTests {
  // @use-case:records.store.record-updates-exclude-other-processes#unit-tests.another-open-of-the-lock-owns-exclusion-during-record-updates
  @Test(arguments: [
    "ending",
    "continuation",
    "pid",
  ])
  func `another open of the lock owns exclusion during record updates`(
    mutation: String,
  ) async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    try await store.create(WaitStage.record(id))
    let held = try Self.hold(id, in: root)
    let clock = ManualClock()
    let competitor: any RecordStoring = FileRecordStore(root: root.url, clock: clock)
    let done = Observed<Bool>()
    let update = Task {
      if mutation == "continuation" {
        try? await competitor.continueWith("next", for: id)
      } else if mutation == "pid" {
        await #expect(throws: RecordStoreFailure.alreadyEnded(id)) {
          try await competitor.recordProcess(123, for: id)
        }
      } else {
        try? await competitor.end(id, with: Ending(state: .succeeded, at: Date()))
      }
      await done.put(true)
    }

    // Parked on its retry is waiting on the kernel lock the holder has; an
    // update that ignored the lock would finish first instead.
    let waited = await finishesFirst {
      await clock.parked(atLeast: 1)
    } before: {
      _ = await done.until { $0.value != nil }
    }
    #expect(waited, "record update must wait for the lock another open holds")
    try Self.endExternally(id, in: root)
    Self.release(held)
    clock.advance(by: .milliseconds(2))
    await update.value

    #expect(try await store.read(id)?.ending?.reason == "external ending")
    if mutation == "continuation" {
      #expect(try await store.read(id)?.continuation == "next")
    }
  }

  // @use-case:end records.store.record-updates-exclude-other-processes#unit-tests.another-open-of-the-lock-owns-exclusion-during-record-updates

  // @use-case:records.store.record-updates-exclude-other-processes#unit-tests.an-ended-record-refuses-a-pid-without-rewriting-it
  @Test func `an ended record refuses a pid without rewriting it`() async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    try await store.create(WaitStage.record(id))
    try await store.end(id, with: Ending(state: .succeeded, at: Date()))
    let before = try await store.read(id)
    await #expect(throws: RecordStoreFailure.alreadyEnded(id)) {
      try await store.recordProcess(123, for: id)
    }
    #expect(try await store.read(id) == before)
  }

  // @use-case:end records.store.record-updates-exclude-other-processes#unit-tests.an-ended-record-refuses-a-pid-without-rewriting-it

  // @use-case:records.store.record-updates-exclude-other-processes#unit-tests.two-independent-stores-accept-exactly-one-competing-ending
  @Test func `two independent stores accept exactly one competing ending`() async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    let first: any RecordStoring = FileRecordStore(root: root.url)
    let second: any RecordStoring = FileRecordStore(root: root.url)
    try await first.create(WaitStage.record(id))
    let accepted = await withTaskGroup(of: Bool.self) { group in
      for store in [first, second] {
        group.addTask {
          do {
            try await store.end(id, with: Ending(state: .succeeded, at: Date()))
            return true
          } catch { return false }
        }
      }
      var count = 0
      for await success in group where success {
        count += 1
      }
      return count
    }
    #expect(accepted == 1)
  }
  // @use-case:end records.store.record-updates-exclude-other-processes#unit-tests.two-independent-stores-accept-exactly-one-competing-ending
}

private extension RecordUpdatesExcludeOtherProcessesTests {
  /// Takes the dispatch's lock through an open of its own, as another
  /// process would: flock contends per open, whichever process made it.
  static func hold(_ id: DispatchID, in root: TemporaryRoot) throws -> Int32 {
    let locks = root.url.appending(path: "dispatches/.locks")
    try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
    let descriptor = open(locks.appending(path: id.value + ".lock").path, O_RDWR | O_CREAT, 0o600)
    try #require(descriptor >= 0)
    try #require(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
    return descriptor
  }

  static func release(_ descriptor: Int32) {
    flock(descriptor, LOCK_UN)
    close(descriptor)
  }

  /// What the holder writes while it has the lock: an ending of its own,
  /// replacing the record file whole.
  static func endExternally(_ id: DispatchID, in root: TemporaryRoot) throws {
    let path = root.url.appending(path: "dispatches/\(id.value)/record.json")
    var record = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any],
    )
    record["ending"] = [
      "state": "failed", "at": "2024-08-30T06:40:00Z", "reason": "external ending",
    ]
    try JSONSerialization.data(withJSONObject: record).write(to: path, options: .atomic)
  }
}
