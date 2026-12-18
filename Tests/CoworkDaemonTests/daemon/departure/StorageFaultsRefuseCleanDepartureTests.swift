import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("daemon.departure.storage-faults-refuse-clean-departure", .timeLimit(.minutes(1)))
struct StorageFaultsRefuseCleanDepartureTests {
  // @use-case:daemon.departure.storage-faults-refuse-clean-departure#unit-tests.a-partial-drain-joins-persisted-workers-and-names-all-failed-endings
  @Test(arguments: [[2], [1, 3]])
  func `a partial drain joins persisted workers and names all failed endings`(
    _ failed: [Int],
  ) async throws {
    let stage = try DaemonStage()
    let store = MockHeldStorage()
    let cancellation = Suspension()
    let launches = MockControlledLaunchers(records: store, cancellation: cancellation)
    let rig = DaemonRig(stage: stage, records: store, launchers: launches)
    let (task, departed) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    for number in 1 ... 3 {
      await session.ask(.start(stage.request(number), row: "c"))
    }
    try #require(await launches.until { $0.handles.count == 3 })
    for number in failed {
      await store.failEnding(DaemonStage.id(number))
    }
    await rig.signals.deliverStop()
    // Every ending is attempted before any worker is signalled, and the
    // signal is held, so departure cannot have come yet.
    try #require(await store.until { $0.endingCalls == 3 })
    #expect(await departed.hasGone == false, "successful claims still owe signal joins")
    #expect(await store.endingCalls == 3, "all ending writes precede signalling")
    await cancellation.release()
    if case let .refused(message, _) = await task.value {
      for number in failed {
        #expect(message.contains(DaemonStage.id(number).value))
      }
    } else {
      Issue.record("partial persistence refuses a clean stop")
    }
    for (index, handle) in await launches.handles.enumerated() {
      #expect(await handle.cancelled == !failed.contains(index + 1))
      await handle.finish()
    }
  }

  // @use-case:end daemon.departure.storage-faults-refuse-clean-departure#unit-tests.a-partial-drain-joins-persisted-workers-and-names-all-failed-endings

  // @use-case:daemon.departure.storage-faults-refuse-clean-departure#unit-tests.an-inherited-ending-write-failure-refuses-clean-shutdown
  @Test func `an inherited ending write failure refuses clean shutdown`() async throws {
    let stage = try DaemonStage()
    let store = MockHeldStorage()
    let id = DaemonStage.id(1)
    try await store.create(stage.leftRunning(1))
    await store.fail(ending: true)
    let daemon = make(stage, store)
    let running = Task { await daemon.run() }
    // Adoption is over before the way in opens.
    await stage.journal.reached("accept")
    #expect(await daemon.attachments.liveCount == 1)
    await stage.signals.deliverStop()
    let departure = await running.value
    #expect(
      isStorageRefusal(departure),
      "a failed durable ending is never a clean stopped departure",
    )
    #expect(await store.records.read(id)?.ending == nil)
  }

  // @use-case:end daemon.departure.storage-faults-refuse-clean-departure#unit-tests.an-inherited-ending-write-failure-refuses-clean-shutdown

  // @use-case:daemon.departure.storage-faults-refuse-clean-departure#unit-tests.an-unsealed-worker-cannot-disappear-as-cleanly-settled
  @Test func `an unsealed worker cannot disappear as cleanly settled`() async throws {
    let stage = try DaemonStage()
    let lingering = ManualClock()
    let spawner = MockSpawner(fallback: .init(lingers: .milliseconds(150)), clock: lingering)
    let store = MockHeldStorage()
    await store.fail(seal: true)
    let held = MockHeldObserver()
    let daemon = make(stage, store, spawner: spawner, held: held)
    let running = Task { await daemon.run() }
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await spawner.until { $0.handles.count == 1 })
    await lingering.advance(by: .milliseconds(150), onceParked: 1)
    try #require(await store.until { $0.sealCalls == 1 })
    // However long the daemon is given after the refused seal, the dispatch
    // stays held.
    #expect(
      await turnsQuietly(stage.clock, by: .seconds(1), laps: 24, parked: 1) {
        await held.until { await daemon.attachments.liveCount == 0 }
      },
      "faulted settlement must remain accounted for",
    )
    await stage.signals.deliverStop()
    #expect(await isStorageRefusal(running.value))
    #expect(await store.output.read(.stdout, of: DaemonStage.id(1)).sealed == false)
  }
  // @use-case:end daemon.departure.storage-faults-refuse-clean-departure#unit-tests.an-unsealed-worker-cannot-disappear-as-cleanly-settled
}

private extension StorageFaultsRefuseCleanDepartureTests {
  func isStorageRefusal(_ departure: Departure) -> Bool {
    if case let .refused(message, status) = departure {
      return status == 74 && (message.contains("disk full") || message.contains("seal refused"))
    }
    return false
  }

  func make(
    _ stage: DaemonStage,
    _ store: MockHeldStorage,
    spawner: MockSpawner? = nil,
    held: MockHeldObserver = MockHeldObserver(),
  ) -> Daemon {
    Daemon(
      configurationPath: stage.configurationPath,
      recordsPath: DaemonStage.recordsPath,
      build: DaemonStage.build,
      executablePath: DaemonStage.ownPath,
      locking: stage.lock,
      detaching: stage.detacher,
      signals: stage.signals,
      accepting: stage.acceptor,
      configuration: stage.configuration,
      records: store,
      launchers: LauncherFactory(
        records: store,
        output: store,
        spawner: spawner ?? stage.spawner,
        coworkExecutable: DaemonStage.ownPath,
        clock: ManualClock(),
      ),
      credentialFile: CredentialFile(besides: stage.configurationPath),
      clock: stage.clock,
      wall: stage.clock,
      failures: MemoryFailureReporter(),
      observingHeld: held,
    )
  }
}
