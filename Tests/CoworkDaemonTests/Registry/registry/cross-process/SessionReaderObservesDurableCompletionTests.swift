import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite(
  "registry.cross-process.session-reader-observes-durable-completion",
  .timeLimit(.minutes(1)),
)
struct SessionReaderObservesDurableCompletionTests {
  // @use-case:registry.cross-process.session-reader-observes-durable-completion#unit-tests.separate-reader
  @Test(arguments: [
    false,
    true,
  ]) func `separate reader`(_ damaged: Bool) async throws {
    try await prove(count: 1, damaged: damaged)
  }

  // @use-case:end registry.cross-process.session-reader-observes-durable-completion#unit-tests.separate-reader

  // @use-case:registry.cross-process.session-reader-observes-durable-completion#unit-tests.multiple-processes
  @Test(.soak) func `multiple processes`() async throws {
    try await prove(count: 8)
  }
  // @use-case:end registry.cross-process.session-reader-observes-durable-completion#unit-tests.multiple-processes
}

private extension SessionReaderObservesDurableCompletionTests {
  /// Each reader is its own connection to the daemon and reads the dispatch
  /// by status, and every look the test takes beside it is through a store
  /// built fresh over the same directory, so nothing it reads can come from
  /// the daemon's memory. Separate operating system processes over a real
  /// socket are the e2e journeys' to prove.
  func prove(count: Int, damaged: Bool = false) async throws {
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records")
    let records = FileRecordStore(root: root)
    let held = MockInterruptedStorage(records: records, output: FileOutputStore(root: root))
    let rig = makeRig(stage: stage, root: root, held: held)
    let (task, departed) = rig.start()
    let readers = try await launchReaders(count: count, rig: rig, root: root)
    // Nothing has let go of a claim yet, so the release below is this one's.
    try #require(await !stage.journal.noted("unlock"))
    await held.cut.hold("beforeSeal")
    await stage.finish(0)
    try #require(await held.cut.until { $0.isHolding })
    try await inspectIntermediate(readers, root: root)
    await held.cut.release()
    try await assertCompleted(readers, root: root, records: records)
    // The daemon lets go of its claim on the dispatch once it has settled.
    await stage.journal.reached("unlock")
    try #require(await stage.journal.noted("unlock"))
    try await assertLater(readers, damaged: damaged, records: records, root: root)
    for reader in readers {
      await reader.hangUp()
    }
    await rig.signals.deliverStop()
    try #require(await departed.until { $0.hasGone })
    _ = await task.value
  }

  /// The first reader starts the dispatch; every reader then reads it
  /// unsettled, by status and on disk.
  func launchReaders(
    count: Int,
    rig: DaemonRig,
    root: URL,
  ) async throws -> [MemorySession] {
    let id = DaemonStage.id(1)
    var readers: [MemorySession] = []
    for _ in 0 ..< count {
      await readers.append(rig.attach())
    }
    let first = try #require(readers.first)
    await first.ask(.start(rig.stage.request(1), row: "c"))
    try #require(await rig.stage.spawner.until { $0.handles.count == 1 })
    for reader in readers {
      let before = try #require(try await FileRecordStore(root: root).read(id))
      #expect(before.ending == nil)
      #expect(before.completion == nil)
      let read = try #require(await Self.status(of: id, by: reader, as: "before"))
      #expect(read.completion == nil)
    }
    return readers
  }

  /// Between the ending and the completion, a fresh read sees the ending and
  /// no completion, and a reader's status is not told the dispatch settled.
  func inspectIntermediate(_ readers: [MemorySession], root: URL) async throws {
    for reader in readers {
      let intermediate = try #require(try await FileRecordStore(root: root)
        .read(DaemonStage.id(1)))
      #expect(intermediate.ending != nil)
      #expect(intermediate.completion == nil)
      let read = try #require(await Self.status(of: DaemonStage.id(1), by: reader, as: "peek"))
      #expect(read.completion == nil, "An ending without its Completion was reported as settled")
    }
  }

  /// Once the daemon settles, every reader's status carries the Completion,
  /// and it is the record a fresh store reads from disk.
  func assertCompleted(
    _ readers: [MemorySession],
    root: URL,
    records: FileRecordStore,
  ) async throws {
    for (index, reader) in readers.enumerated() {
      // Read until the settlement shows, for as long as the suite allows: a
      // budget of reads can run out on a runner too busy to settle in time.
      var settled: Record?
      var attempt = 0
      while settled == nil, !Task.isCancelled {
        defer { attempt += 1 }
        let read = await Self.status(
          of: DaemonStage.id(1),
          by: reader,
          as: "after-\(index)-\(attempt)",
        )
        if read?.completion != nil {
          settled = read
        } else {
          try await Task.sleep(for: .milliseconds(5))
        }
      }
      let read = try #require(settled, "A reader never read the settlement")
      let after = try #require(try await FileRecordStore(root: root).read(DaemonStage.id(1)))
      #expect(after.completion != nil)
      #expect(after.ending == read.ending)
      #expect(try await after == records.read(DaemonStage.id(1)))
    }
  }

  /// A later look at a record removed or damaged since reports exactly that,
  /// never the completed record an earlier look returned.
  func assertLater(
    _ readers: [MemorySession],
    damaged: Bool,
    records: FileRecordStore,
    root: URL,
  ) async throws {
    if damaged {
      let path = root.appending(path: "dispatches/\(DaemonStage.id(1).value)/record.json")
      try Data("broken record".utf8).write(to: path)
    } else {
      try await records.remove(DaemonStage.id(1))
    }
    for _ in readers {
      do {
        let later = try await FileRecordStore(root: root).read(DaemonStage.id(1))
        #expect(!damaged)
        #expect(later == nil)
      } catch {
        #expect(damaged)
      }
    }
  }

  /// The record a reader's status ask answers with, if it answers with one.
  static func status(
    of id: DispatchID,
    by reader: MemorySession,
    as request: String,
  ) async -> Record? {
    await reader.ask(.status(request: request, id: id.value))
    guard case let .status(record) = await reader.answer(for: request)?.result else {
      return nil
    }
    return record
  }

  func makeRig(
    stage: DaemonStage,
    root: URL,
    held: MockInterruptedStorage,
  ) -> DaemonRig {
    DaemonRig(
      stage: stage,
      recordsPath: root.path,
      records: held,
      output: held,
      launchers: LauncherFactory(
        records: held,
        output: held,
        spawner: stage.spawner,
        coworkExecutable: DaemonStage.ownPath,
        clock: ManualClock(),
      ),
    )
  }
}
