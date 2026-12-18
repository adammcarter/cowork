import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.singleness.a-records-root-has-one-serving-daemon")
struct ARecordsRootHasOneServingDaemonTests {
  // @use-case:daemon.singleness.a-records-root-has-one-serving-daemon#unit-tests.two-configurations-sharing-records-refuse-the-second-daemon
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
    let (two, _) = second.start()
    #expect(await two.value == .alreadyServed)
    #expect(await stage.detacher.sessionsTaken == 1)
    await second.stop(two)
    await first.stop(one)
    await session.hangUp()
  }
  // @use-case:end daemon.singleness.a-records-root-has-one-serving-daemon#unit-tests.two-configurations-sharing-records-refuse-the-second-daemon
}
