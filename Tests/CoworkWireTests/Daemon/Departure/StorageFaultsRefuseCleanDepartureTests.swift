//: @use-case:daemon.departure.storage_faults_refuse_clean_departure
import CoworkConfig
import CoworkRecords
import CoworkWire
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("daemon.departure.storage_faults_refuse_clean_departure")
struct StorageFaultsRefuseCleanDepartureTests {
  @Test func `an inherited ending write failure refuses clean shutdown`() async throws {
    let stage = try DaemonStage()
    let store = HeldStorage()
    let id = DaemonStage.id(1)
    try await store.create(stage.leftRunning(1))
    await store.fail(ending: true)
    let daemon = make(stage, store)
    let running = Task { await daemon.run() }
    #expect(await eventually { await daemon.attachments.liveCount == 1 })
    await stage.signals.deliverStop()
    let departure = await running.value
    #expect(
      isStorageRefusal(departure),
      "a failed durable ending is never a clean stopped departure",
    )
    #expect(await store.records.read(id)?.ending == nil)
  }

  @Test func `an unsealed worker cannot disappear as cleanly settled`() async throws {
    let stage = try DaemonStage(script: .init(lingers: .milliseconds(150)))
    let store = HeldStorage()
    await store.fail(seal: true)
    let daemon = make(stage, store)
    let running = Task { await daemon.run() }
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await store.sealCalls == 1 })
    try await Task.sleep(for: .milliseconds(30))
    #expect(await daemon.attachments.liveCount == 1, "faulted settlement must remain accounted for")
    await stage.signals.deliverStop()
    #expect(await isStorageRefusal(running.value))
    #expect(await store.output.read(.stdout, of: DaemonStage.id(1)).sealed == false)
  }
}

private extension StorageFaultsRefuseCleanDepartureTests {
  func isStorageRefusal(_ departure: Departure) -> Bool {
    if case let .refused(message, status) = departure {
      return status == 74 && (message.contains("disk full") || message.contains("seal refused"))
    }
    return false
  }

  func make(_ stage: DaemonStage, _ store: HeldStorage) -> Daemon {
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
        spawner: stage.spawner,
        coworkExecutable: DaemonStage.ownPath,
      ),
      credentialFile: CredentialFile(besides: stage.configurationPath),
      clock: stage.clock,
      wall: stage.clock,
    )
  }
}

//: @use-case:end daemon.departure.storage_faults_refuse_clean_departure
