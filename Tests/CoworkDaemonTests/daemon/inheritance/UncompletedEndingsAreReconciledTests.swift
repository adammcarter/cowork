import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.uncompleted-endings-are-reconciled")
struct UncompletedEndingsAreReconciledTests {
  // @use-case:daemon.inheritance.uncompleted-endings-are-reconciled#unit-tests.verified-process
  @Test(arguments: [DispatchState.cancelled, .succeeded, .failed])
  func `verified process`(state: DispatchState) async throws {
    let stage = try DaemonStage()
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let birth = try #require(SystemProcessIdentity().startTime(of: process.pid))
    var record = stage.leftRunning(1)
    record.pid = process.pid
    record.processStartTime = birth
    record.ending = Ending(state: state, at: Date(), reason: "the predecessor chose")
    record.launchFiles = []
    let id = record.id
    try await stage.records.create(record)
    try await stage.output.append(Data("kept".utf8), to: .stdout, of: record.id)
    // The manifest must precede the ending, as it does for a real launch.
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    if state != .cancelled {
      #expect(SystemProcessIdentity().startTime(of: process.pid) == birth)
      #expect(await stage.daemon.attachments.holding(record.id)?.handle != nil)
      #expect(try await stage.records.read(record.id)?.completion == nil)
      await process.stop(gracePeriod: .zero)
    }
    #expect(await eventually {
      await (try? stage.records.read(id))?.completion != nil
    })
    #expect(SystemProcessIdentity().startTime(of: process.pid) == nil)
    #expect(try await stage.records.read(record.id)?.ending == record.ending)
    #expect(try await stage.records.read(record.id)?.completion?.processObserved == true)
    #expect(await stage.output.read(.stdout, of: record.id).sealed)
    #expect(await stage.spawner.specs.isEmpty)
    await process.stop(gracePeriod: .zero)
    await stage.stop(running)
  }

  // @use-case:end daemon.inheritance.uncompleted-endings-are-reconciled#unit-tests.verified-process

  // @use-case:daemon.inheritance.uncompleted-endings-are-reconciled#unit-tests.legacy-facts-remain-explicitly-unproven
  @Test(arguments: [false, true])
  func `legacy facts remain explicitly unproven`(ended: Bool) async throws {
    let stage = try DaemonStage()
    var record = stage.leftRunning(1)
    if ended {
      record.ending = Ending(state: .succeeded, at: Date())
    }
    try await stage.records.create(record)
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    let completed = try await stage.records.read(record.id)?.completion
    #expect(completed?.processObserved == false)
    #expect(completed?.notes.contains { $0.contains("identity") } == true)
    #expect(completed?.notes.contains { $0.contains("manifest") } == true)
    #expect(await stage.daemon.attachments.inheritanceRefusals.contains { $0.contains("unproven") })
    #expect(try await stage.records.read(record.id)?.ending?.state == (ended ? .succeeded : .lost))
    #expect(await stage.output.read(.stdout, of: record.id).sealed)
    await stage.stop(running)
  }
  // @use-case:end daemon.inheritance.uncompleted-endings-are-reconciled#unit-tests.legacy-facts-remain-explicitly-unproven
}
