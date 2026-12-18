import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.singleness.a-listener-failure-releases-the-daemon")
struct AListenerFailureReleasesTheDaemonTests {
  // @use-case:daemon.singleness.a-listener-failure-releases-the-daemon#unit-tests.a-fatal-accept-failure-after-startup-publishes-refusal-and-frees-the-lease
  @Test func `a fatal accept failure after startup publishes refusal and frees the lease`(
  ) async throws {
    let stage = try DaemonStage()
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    let listener = MemoryListener()
    let acceptor = SocketAcceptor(at: address, over: listener)
    let rig = DaemonRig(stage: stage, accepting: acceptor)
    let (task, _) = rig.start()
    await listener.waitUntilAccepting()
    #expect(await listener.takes.count == 1)
    await listener.failAccepting(with: .couldNotTakeTheAddress(
      address.path,
      reason: "fatal accept",
    ))
    if case let .refused(message, _) = await task.value {
      #expect(message.contains("fatal accept"))
    } else {
      Issue.record("a fatal accept failure must publish a refused departure")
    }
    let next = DaemonRig(stage: stage)
    let (successor, _) = next.start()
    let session = await next.attach()
    #expect(await eventually { await session.greeting != nil })
    await next.stop(successor)
  }

  // @use-case:end daemon.singleness.a-listener-failure-releases-the-daemon#unit-tests.a-fatal-accept-failure-after-startup-publishes-refusal-and-frees-the-lease

  // @use-case:daemon.singleness.a-listener-failure-releases-the-daemon#unit-tests.an-occupied-address-reports-failure-and-releases-both-locks
  @Test func `an occupied address reports failure and releases both locks`() async throws {
    let stage = try DaemonStage()
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    try FileManager.default.createDirectory(
      atPath: address.path,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    let acceptor = SocketAcceptor(at: address, over: UnixListener())
    let rig = DaemonRig(
      stage: stage,
      recordsPath: stage.root.url.appending(path: "records").path(),
      locking: FileLock(),
      accepting: acceptor,
    )
    let (task, _) = rig.start()
    if case let .refused(message, status) = await task.value {
      #expect(await acceptor.refusal != nil)
      #expect(message.contains(address.path))
      #expect(status != 0)
    } else {
      Issue.record("listener failure must be a refused departure")
    }
    try FileManager.default.removeItem(atPath: address.path)
    let successor = DaemonRig(stage: stage, recordsPath: rig.recordsPath, locking: FileLock())
    let (next, _) = successor.start()
    let session = await successor.attach()
    #expect(await eventually { await session.greeting != nil })
    await successor.stop(next)
    await session.hangUp()
  }
  // @use-case:end daemon.singleness.a-listener-failure-releases-the-daemon#unit-tests.an-occupied-address-reports-failure-and-releases-both-locks
}
