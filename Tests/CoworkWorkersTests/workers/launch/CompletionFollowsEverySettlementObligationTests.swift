import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.completion-follows-every-settlement-obligation", .timeLimit(.minutes(1)))
struct CompletionFollowsEverySettlementObligationTests {
  // @use-case:workers.launch.completion-follows-every-settlement-obligation#unit-tests.completion-follows-seal-and-cleanup
  @Test func `completion follows seal and cleanup`() async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    await store.hold("seal")
    let files = MemoryLaunchFiles()
    let settler = Settler(id: id, records: store, output: store, files: files)
    let task = Task { await settler.settle(Ending(state: .succeeded, at: Date())) }
    try #require(await store.until { $0.isHolding })
    #expect(await store.records.read(id)?.ending != nil)
    #expect(await store.records.read(id)?.completion == nil)
    #expect(!files.wasRemoved(id))
    await store.release()
    await task.value
    _ = try await settler.settled()
    #expect(await store.records.read(id)?.completion != nil)
    #expect(await store.output.read(.stdout, of: id).sealed)
    #expect(files.wasRemoved(id))
  }

  // @use-case:end workers.launch.completion-follows-every-settlement-obligation#unit-tests.completion-follows-seal-and-cleanup

  // @use-case:workers.launch.completion-follows-every-settlement-obligation#unit-tests.an-already-sealed-output-can-finish-settlement
  @Test func `an already sealed output can finish settlement`() async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    let ending = Ending(state: .cancelled, at: Date())
    try await store.end(id, with: ending)
    try await store.seal(id)
    let settler = Settler(id: id, records: store, output: store, files: MemoryLaunchFiles())
    await settler.settle(Ending(state: .failed, at: Date()))
    #expect(try await settler.settled() == ending)
    #expect(await store.records.read(id)?.completion != nil)
  }

  // @use-case:end workers.launch.completion-follows-every-settlement-obligation#unit-tests.an-already-sealed-output-can-finish-settlement

  // @use-case:workers.launch.completion-follows-every-settlement-obligation#unit-tests.faults-leave-durable-uncompleted-work
  @Test(arguments: ["ending", "seal", "cleanup", "complete", "faultWrite"])
  func `faults leave durable uncompleted work`(step: String) async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    let files = MemoryLaunchFiles()
    files.refusesCleanup = step == "cleanup"
    await store.fail(ending: step == "ending", seal: step == "seal" || step == "faultWrite")
    await store.failCompletion(step == "complete")
    await store.failFaultWrite(step == "faultWrite")
    let settler = Settler(id: id, records: store, output: store, files: files)
    await settler.settle(Ending(state: .succeeded, at: Date()))
    await #expect(throws: SettlementFault.self) { try await settler.settled() }
    #expect(await store.records.read(id)?.completion == nil)
    #expect(await store.records.read(id)?.settlementFault != nil || step == "faultWrite")
  }

  // @use-case:end workers.launch.completion-follows-every-settlement-obligation#unit-tests.faults-leave-durable-uncompleted-work

  // @use-case:workers.launch.completion-follows-every-settlement-obligation#unit-tests.a-partial-seal-is-resumable
  @Test func `a partial seal is resumable`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    try await output.create(id)
    try await output.append(Data("out".utf8), to: .stdout, of: id)
    let stderr = root.url.appending(path: "dispatches/\(id.value)/stderr.log")
    try FileManager.default.createDirectory(at: stderr, withIntermediateDirectories: false)
    let first = Settler(id: id, records: records, output: output, files: MemoryLaunchFiles())
    await first.settle(Ending(state: .succeeded, at: Date()))
    await #expect(throws: SettlementFault.self) { try await first.settled() }
    #expect(try await records.read(id)?.completion == nil)
    #expect(try await output.read(.stdout, of: id).sealed == false)
    try FileManager.default.removeItem(at: stderr)
    let successor = Settler(
      id: id,
      records: records,
      output: FileOutputStore(root: root.url),
      files: MemoryLaunchFiles(),
    )
    await successor.settle(Ending(state: .failed, at: Date()))
    #expect(try await successor.settled().state == .succeeded)
    #expect(try await records.read(id)?.completion != nil)
    #expect(try await records.read(id)?.settlementFault == nil)
  }

  // @use-case:end workers.launch.completion-follows-every-settlement-obligation#unit-tests.a-partial-seal-is-resumable

  // @use-case:workers.launch.completion-follows-every-settlement-obligation#unit-tests.a-legacy-partial-seal-still-finalizes-stream-permissions
  @Test func `a legacy partial seal still finalizes stream permissions`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    try await output.create(id)
    try await output.append(Data("out".utf8), to: .stdout, of: id)
    let ending = Ending(state: .succeeded, at: Date())
    try await records.end(id, with: ending)
    try await output.seal(id)
    // An old seal persisted its ledger before closing stream permissions.
    let path = root.url.appending(path: "dispatches/\(id.value)/stdout.log").path
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    let successor = Settler(
      id: id,
      records: records,
      output: FileOutputStore(root: root.url),
      files: MemoryLaunchFiles(),
    )
    await successor.settle(ending)
    _ = try await successor.settled()
    let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    #expect(mode == 0o400)
    #expect(try await records.read(id)?.completion != nil)
  }

  // @use-case:end workers.launch.completion-follows-every-settlement-obligation#unit-tests.a-legacy-partial-seal-still-finalizes-stream-permissions

  // @use-case:workers.launch.completion-follows-every-settlement-obligation#unit-tests.a-refused-spawn-does-not-claim-process-observation
  @Test func `a refused spawn does not claim process observation`() async throws {
    let stage = LaunchStage(script: .init(refusal: .noSuchExecutable("/absent")))
    await #expect(throws: LaunchRefusal.self) { try await stage.launch() }
    let completed = try #require(await stage.records.read(stage.id)?.completion)
    #expect(completed.processObserved == false)
    #expect(completed.notes.contains("no process was launched"))
  }
  // @use-case:end workers.launch.completion-follows-every-settlement-obligation#unit-tests.a-refused-spawn-does-not-claim-process-observation
}
