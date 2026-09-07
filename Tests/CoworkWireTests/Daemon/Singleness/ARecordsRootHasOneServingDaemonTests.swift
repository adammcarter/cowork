//: @use-case:daemon.singleness.a_records_root_has_one_serving_daemon
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

@Suite("daemon.singleness.a_records_root_has_one_serving_daemon")
struct ARecordsRootHasOneServingDaemonTests {
  @Test func `two configurations sharing records refuse the second daemon`() async throws {
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records").path()
    let first = DaemonRig(stage: stage, recordsPath: root, locking: FileLock())
    let second = DaemonRig(
      stage: stage,
      recordsPath: root,
      configurationPath: stage.root.url.appending(path: "other.toml").path(),
      locking: FileLock(),
    )
    let (one, _) = first.start()
    let session = await first.attach()
    #expect(await eventually { await session.greeting != nil })
    let (two, departed) = second.start()
    #expect(await eventually(within: .milliseconds(200)) { await departed.hasGone })
    #expect(await departed.departure == .alreadyServed)
    #expect(await stage.detacher.sessionsTaken == 1)
    await second.stop(two)
    await first.stop(one)
    await session.hangUp()
  }
}

//: @use-case:end daemon.singleness.a_records_root_has_one_serving_daemon
