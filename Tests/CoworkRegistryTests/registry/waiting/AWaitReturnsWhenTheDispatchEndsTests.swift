import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

/// A caller that started a worker asks one question: is it done yet. The
/// settlement itself wakes the caller, so the answer arrives the moment the work
/// is over rather than at whatever tick somebody thought to look on — and it
/// arrives the same way whether the worker exited, was cancelled, ran out of
/// time, or never started at all.
@Suite("registry.waiting.a-wait-returns-when-the-dispatch-ends", .timeLimit(.minutes(1)))
struct AWaitReturnsWhenTheDispatchEndsTests {
  // @use-case:registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-wait-is-released-by-the-launcher-s-own-settlement
  @Test func `a wait is released by the launcher's own settlement`() async throws {
    /// The real path end to end: a launch, its process ending, the settler
    /// sealing it, and the wait coming back. Nothing here stands in for the
    /// settlement — a second source of endings is the defect this avoids.
    let records = MemoryRecordStore()
    let bounds = ManualClock()
    let lifetime = ManualClock()
    let waits = Waits(records: records, clock: bounds, rereading: ManualClock())
    let stage = LaunchStage(
      script: .init(lingers: .milliseconds(50)),
      clock: lifetime,
      records: records,
      watching: waits,
    )
    _ = try await stage.launch()

    async let waiting = waits.wait(for: stage.id, bound: .seconds(3600))
    await bounds.parked(atLeast: 1)
    await lifetime.advance(by: .milliseconds(50), onceParked: 1)
    let waited = await waiting
    #expect(ended(waited)?.state == .succeeded)
    #expect(ended(waited)?.exitStatus == 0)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-wait-is-released-by-the-launcher-s-own-settlement

  // @use-case:registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-wait-parked-on-running-work-is-released-the-moment-it-settles
  @Test func `a wait parked on running work is released the moment it settles`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    await stage.clock.parked(atLeast: 1)

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    #expect(await ended(waited)?.state == .succeeded)
    #expect(await stage.waits.parkedCount == 0)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-wait-parked-on-running-work-is-released-the-moment-it-settles

  // @use-case:registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.every-kind-of-ending-releases-a-parked-wait
  @Test(arguments: [DispatchState.succeeded, .failed, .cancelled, .timedOut, .orphaned])
  func `every kind of ending releases a parked wait`(kind: DispatchState) async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    await stage.clock.parked(atLeast: 1)

    await stage.settle(id, stage.ending(kind, reason: "because"))
    #expect(await ended(waited)?.state == kind)
    #expect(await ended(waited)?.reason == "because")
  }

  // @use-case:end registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.every-kind-of-ending-releases-a-parked-wait

  // @use-case:registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-launch-refused-before-any-process-existed-is-an-ending-a-wait-can-read
  @Test func `a launch refused before any process existed is an ending a wait can read`(
  ) async throws {
    /// A refusal ends the record as failed, so the work is not left running on
    /// paper — and a caller waiting on it is owed that ending like any other.
    let records = MemoryRecordStore()
    let waits = Waits(records: records, clock: ManualClock())
    let stage = LaunchStage(
      script: .init(refusal: .noSuchExecutable("/bin/c")),
      records: records,
      watching: waits,
    )
    do {
      _ = try await stage.launch()
      Issue.record("a spawn that cannot happen is a refusal")
      return
    } catch {
      #expect(error == .spawn(.noSuchExecutable("/bin/c")))
    }

    #expect(await ended(waits.wait(for: stage.id, bound: .zero))?.state == .failed)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-launch-refused-before-any-process-existed-is-an-ending-a-wait-can-read

  // @use-case:registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-settlement-that-lands-while-the-wait-is-reading-the-ledger-is-not-lost
  @Test func `a settlement that lands while the wait is reading the ledger is not lost`() async {
    /// THE LOST WAKEUP. Read the record, find it live, then park — and a
    /// settlement landing in between is a settlement nobody is registered for,
    /// after which the caller sleeps out its whole bound on work that finished.
    /// Here the read is held open, the settlement is made to land inside it, and
    /// the wait must still come back with the ending.
    let inner = MemoryRecordStore()
    let ledger = SlowLedger(inner)
    let waits = Waits(records: ledger, clock: ManualClock())
    let id = WaitStage.mint()
    try? await inner.create(WaitStage.record(id))
    await ledger.holdTheNextRead()

    async let waited = waits.wait(for: id, bound: .seconds(3600))
    #expect(await ledger.until { $0.isHolding })

    let ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    try? await inner.end(id, with: ending)
    try? await inner.complete(id, with: Completion(at: ending.at, processObserved: true))
    await waits.settled(id, with: ending)
    await ledger.letGo()

    #expect(await ended(waited)?.state == .succeeded)
  }

  // @use-case:end registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.a-settlement-that-lands-while-the-wait-is-reading-the-ledger-is-not-lost

  // @use-case:registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.the-ending-a-wait-comes-back-with-is-the-one-the-ledger-holds
  @Test func `the ending a wait comes back with is the one the ledger holds`() async {
    /// Told one thing and holding another, the ledger wins: a caller reading a
    /// wait must never be handed an ending the records beside it disagree with.
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    await stage.clock.parked(atLeast: 1)

    try? await stage.records.end(
      id,
      with: stage.ending(.failed, exitStatus: 3, reason: "the ledger's"),
    )
    try? await stage.records.complete(id, with: Completion(at: Date(), processObserved: true))
    await stage.waits.settled(id, with: stage.ending(.succeeded, reason: "not the ledger's"))
    #expect(await ended(waited)?.reason == "the ledger's")
  }
  // @use-case:end registry.waiting.a-wait-returns-when-the-dispatch-ends#unit-tests.the-ending-a-wait-comes-back-with-is-the-one-the-ledger-holds
}

// MARK: - Helpers

private extension AWaitReturnsWhenTheDispatchEndsTests {
  func ended(_ waited: Waited?) -> Ending? {
    guard case let .ended(ending) = waited else { return nil }
    return ending
  }

  /// A ledger whose next read can be held open, so a settlement can be made to
  /// land exactly while a wait is looking at the record — and, crucially, the
  /// read answers with the record AS IT WAS when the read began.
  actor SlowLedger: RecordStoring, Changing {
    nonisolated let changes = Tally()
    private let inner: MemoryRecordStore
    private var holdNext = false
    private var held: [CheckedContinuation<Void, Never>] = [] {
      didSet { changes.add("changed") }
    }

    init(_ inner: MemoryRecordStore) {
      self.inner = inner
    }

    var isHolding: Bool {
      !held.isEmpty
    }

    func holdTheNextRead() {
      holdNext = true
    }

    func letGo() {
      let waiting = held
      held = []
      holdNext = false
      for waiter in waiting {
        waiter.resume()
      }
    }

    func read(_ id: DispatchID) async -> Record? {
      let snapshot = await inner.read(id)
      if holdNext {
        holdNext = false
        await withCheckedContinuation { held.append($0) }
      }
      return snapshot
    }

    func converse(_ id: DispatchID, _ command: ConversationCommand)
      async throws(ConversationFailure) -> ConversationJournal
    {
      try await inner.converse(id, command)
    }

    func create(_ record: Record) async throws(RecordStoreFailure) {
      try await inner.create(record)
    }

    func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
      try await inner.end(id, with: ending)
    }

    func complete(
      _ id: DispatchID, with completion: Completion,
    ) async throws(RecordStoreFailure) {
      try await inner.complete(id, with: completion)
    }

    func plan(_ file: LaunchFile, for id: DispatchID) async throws(RecordStoreFailure) {
      try await inner.plan(file, for: id)
    }

    func fault(
      _ id: DispatchID,
      because word: String,
      detail: String?,
    ) async throws(RecordStoreFailure) {
      try await inner.fault(id, because: word, detail: detail)
    }

    func continueWith(_ continuation: String, for id: DispatchID) async throws(RecordStoreFailure) {
      try await inner.continueWith(continuation, for: id)
    }

    func recordProcess(
      _ pid: Int32,
      startedAt: ProcessStartTime?,
      for id: DispatchID,
    ) async throws(RecordStoreFailure) {
      try await inner.recordProcess(pid, startedAt: startedAt, for: id)
    }

    func list() async -> [Record] {
      await inner.list()
    }

    func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
      try await inner.remove(id)
    }
  }
}
