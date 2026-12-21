import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Over a real record store whose folder is really made unreadable. The watch
/// sleeps on the stage's clock, so the daemon is between two looks whenever one
/// sleeper is parked there.
@Suite("daemon.inheritance.a-failed-look-at-the-records-is-tried-again", .timeLimit(.minutes(1)))
struct AFailedLookAtTheRecordsIsTriedAgainTests {
  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.the-daemon-and-its-worker-outlive-the-failure
  @Test func `the daemon and its worker outlive the failure`() async throws {
    let shelf = try Shelf()
    let worker = try await shelf.leaveRunning([1])
    let waiting = try await shelf.leaveRunning([2])
    let predecessor = try await shelf.predecessorHolds(2)
    let (task, departed) = shelf.rig.start()
    try #require(await shelf.rig.held.holds(exactly: 1))
    await shelf.stage.clock.parked(atLeast: 1)

    try shelf.hideFolder()
    defer { try? shelf.showFolder() }
    await predecessor.release()
    try #require(await shelf.looks(5, without: departed), "a failed look is not a departure")
    #expect(shelf.processes.isAlive(worker.pids[0]))
    #expect(await shelf.rig.daemon.attachments.liveCount == 1)

    try shelf.showFolder()
    #expect(try await shelf.records.read(DaemonStage.id(1))?.ending == nil)
    try #require(await ticking(shelf.stage.clock, by: .seconds(60)) {
      await shelf.rig.held.holds(exactly: 2)
    })
    #expect(shelf.processes.isAlive(waiting.pids[0]))
    await shelf.rig.stop(task)
  }

  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.the-daemon-and-its-worker-outlive-the-failure

  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.one-line-for-each-run-of-failures
  @Test func `the log has one line for each run of failures`() async throws {
    let shelf = try Shelf()
    let (task, departed) = shelf.rig.start()
    await shelf.stage.clock.parked(atLeast: 1)

    try shelf.hideFolder()
    defer { try? shelf.showFolder() }
    try #require(await shelf.looks(3, without: departed))
    let first = await shelf.stage.log.lines
    #expect(first.count == 1)
    #expect(first.allSatisfy { $0.hasPrefix("cowork: error daemon.inherit_retrying detail=") })

    try shelf.showFolder()
    try #require(await shelf.looks(2, without: departed))
    #expect(await shelf.stage.log.lines == first, "a look that succeeds is not written down")

    try shelf.hideFolder()
    try #require(await shelf.looks(3, without: departed))
    #expect(await shelf.stage.log.lines.count == 2)

    try shelf.showFolder()
    await shelf.rig.stop(task)
  }

  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.one-line-for-each-run-of-failures

  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.the-next-look-waits-longer-after-a-failure
  @Test func `the next look waits longer after a failure`() async throws {
    let shelf = try Shelf()
    let (task, departed) = shelf.rig.start()
    await shelf.stage.clock.parked(atLeast: 1)

    try shelf.hideFolder()
    defer { try? shelf.showFolder() }
    try #require(await shelf.looks(1, every: .seconds(1), without: departed))
    // Turning the dial wakes a paid sleeper before it returns, so a watch still
    // parked straight afterwards is one that was not due.
    shelf.stage.clock.advance(by: .seconds(3))
    #expect(shelf.stage.clock.sleeping == 1, "three seconds is too soon after a failure")

    try shelf.showFolder()
    try #require(await shelf.looks(1, every: .seconds(1), without: departed))
    shelf.stage.clock.advance(by: .seconds(1))
    #expect(shelf.stage.clock.sleeping == 0, "the usual second is enough after a success")
    await shelf.rig.stop(task)
  }

  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.the-next-look-waits-longer-after-a-failure

  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.one-bad-claim-does-not-hold-up-the-rest
  @Test func `one bad claim does not hold up the rest`() async throws {
    let shelf = try Shelf()
    _ = try await shelf.leaveRunning([1, 2])
    _ = try await shelf.predecessorHolds(1)
    let second = try await shelf.predecessorHolds(2)
    let (task, departed) = shelf.rig.start()
    await shelf.stage.clock.parked(atLeast: 1)
    let attachments = shelf.rig.daemon.attachments
    try await shelf.leaveCompleted(3)
    await attachments.take(HeldDispatch(id: DaemonStage.id(3), session: "s_one"))

    await shelf.stage.lock.unreachable(for: shelf.claimPath(1))
    await second.release()
    try #require(await shelf.looks(1, without: departed))

    #expect(await attachments.holding(DaemonStage.id(1)) == nil)
    #expect(await attachments.holding(DaemonStage.id(2)) != nil)
    #expect(await attachments.holding(DaemonStage.id(3)) == nil)
    #expect(await shelf.stage.log.lines.count == 1)
    await shelf.rig.stop(task)
  }

  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.one-bad-claim-does-not-hold-up-the-rest

  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.a-claim-is-let-go-when-its-record-cannot-be-read
  @Test func `a claim is let go when its record cannot be read`() async throws {
    let shelf = try Shelf()
    _ = try await shelf.leaveRunning([1])
    let predecessor = try await shelf.predecessorHolds(1)
    let (task, departed) = shelf.rig.start()
    await shelf.stage.clock.parked(atLeast: 1)

    // The look has listed the record and claimed it once it stands at the gate.
    await shelf.gate.shut(DaemonStage.id(1))
    await predecessor.release()
    await shelf.stage.clock.advance(by: .seconds(1), onceParked: 1)
    try #require(await shelf.gate.until { $0.arrived == 1 })
    try shelf.hideRecord(1)
    await shelf.gate.open()
    try #require(await shelf.settles(without: departed))
    #expect(await shelf.rig.daemon.attachments.liveCount == 0)

    try shelf.showRecord(1)
    try #require(await shelf.looks(2, without: departed))
    #expect(await shelf.rig.daemon.attachments.liveCount == 1)
    await shelf.rig.stop(task)
  }

  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.a-claim-is-let-go-when-its-record-cannot-be-read

  // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.a-retired-daemon-still-leaves
  @Test func `a retired daemon still leaves`() async throws {
    let shelf = try Shelf()
    let (task, departed) = shelf.rig.start()
    await shelf.stage.clock.parked(atLeast: 1)

    try shelf.hideFolder()
    defer { try? shelf.showFolder() }
    await shelf.rig.daemon.attachments.retire(because: "asked to")
    try #require(await ticking(shelf.stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })

    #expect(await task.value == .retired("asked to"))
  }

  // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#unit-tests.a-retired-daemon-still-leaves
}

private extension AFailedLookAtTheRecordsIsTriedAgainTests {
  /// One daemon over a records folder on disk that a test can hide and show.
  struct Shelf {
    let stage: DaemonStage
    let rig: DaemonRig
    let records: FileRecordStore
    let gate: MockGatedRecords
    let processes = MockProcessTable()
    private let root: URL

    init() throws {
      stage = try DaemonStage()
      root = stage.root.url.appending(path: "records")
      records = FileRecordStore(root: root)
      gate = MockGatedRecords(records)
      try FileManager.default.createDirectory(
        at: root.appending(path: "dispatches"),
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
      rig = DaemonRig(
        stage: stage,
        recordsPath: root.path(),
        records: gate,
        output: FileOutputStore(root: root),
        processes: processes,
      )
    }

    func leaveRunning(_ numbers: [Int]) async throws -> MockInheritedWorkers {
      try await MockInheritedWorkers(
        numbers.map { stage.leftRunning($0) },
        records: records,
        processes: processes,
      )
    }

    func leaveCompleted(_ number: Int) async throws {
      let id = DaemonStage.id(number)
      try await records.create(stage.leftRunning(number))
      try await records.end(id, with: Ending(state: .succeeded, at: Date()))
      try await records.complete(id, with: Completion(at: Date(), processObserved: true))
    }

    func claimPath(_ number: Int) -> String {
      root.appending(path: ".draining/\(DaemonStage.id(number).value)").path()
    }

    func predecessorHolds(_ number: Int) async throws -> any LockHolding {
      try await stage.lock.takeOwnership(at: claimPath(number))
    }

    /// Gives the watch `count` looks; false when the daemon left instead.
    func looks(
      _ count: Int,
      every step: Duration = .seconds(60),
      without departed: Departed,
    ) async -> Bool {
      await turnsQuietly(stage.clock, by: step, laps: count, parked: 1) {
        await departed.until { $0.hasGone }
      }
    }

    /// The look under way finishes; false when the daemon left instead.
    func settles(without departed: Departed) async -> Bool {
      await looks(0, without: departed)
    }

    func hideFolder() throws {
      try permit(0, "dispatches")
    }

    func showFolder() throws {
      try permit(0o700, "dispatches")
    }

    func hideRecord(_ number: Int) throws {
      try permit(0, "dispatches/\(DaemonStage.id(number).value)/record.json")
    }

    func showRecord(_ number: Int) throws {
      try permit(0o600, "dispatches/\(DaemonStage.id(number).value)/record.json")
    }

    private func permit(_ mode: Int, _ path: String) throws {
      try FileManager.default.setAttributes(
        [.posixPermissions: mode],
        ofItemAtPath: root.appending(path: path).path(percentEncoded: false),
      )
    }
  }
}
