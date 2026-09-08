//: @use-case:daemon.singleness.a_listener_failure_releases_the_daemon
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

@Suite("daemon.singleness.a_listener_failure_releases_the_daemon")
struct AListenerFailureReleasesTheDaemonTests {
  @Test func `a fatal accept failure after startup publishes refusal and frees the lease`(
  ) async throws {
    let stage = try DaemonStage()
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    let listener = MemoryListener()
    let acceptor = SocketAcceptor(at: address, over: listener)
    let rig = DaemonRig(stage: stage, accepting: acceptor)
    let (task, departed) = rig.start()
    #expect(await eventually { await listener.takes.count == 1 })
    await listener.failAccepting(with: .couldNotTakeTheAddress(
      address.path,
      reason: "fatal accept",
    ))
    #expect(await eventually(within: .milliseconds(200)) { await departed.hasGone })
    if case let .refused(message, _) = await departed.departure {
      #expect(message.contains("fatal accept"))
    } else {
      Issue.record("a fatal accept failure must publish a refused departure")
    }
    await rig.stop(task)
    let next = DaemonRig(stage: stage)
    let (successor, _) = next.start()
    let session = await next.attach()
    #expect(await eventually { await session.greeting != nil })
    await next.stop(successor)
  }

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
    let (task, departed) = rig.start()
    #expect(await eventually { await acceptor.refusal != nil })
    #expect(await eventually(within: .milliseconds(200)) { await departed.hasGone })
    if case let .refused(message, status) = await departed.departure {
      #expect(message.contains(address.path))
      #expect(status != 0)
    } else {
      Issue.record("listener failure must be a refused departure")
    }
    // Cleanup also releases a broken implementation, so red never hangs the runner.
    await rig.stop(task)
    try FileManager.default.removeItem(atPath: address.path)
    let successor = DaemonRig(stage: stage, recordsPath: rig.recordsPath, locking: FileLock())
    let (next, _) = successor.start()
    let session = await successor.attach()
    #expect(await eventually { await session.greeting != nil })
    await successor.stop(next)
    await session.hangUp()
  }
}

//: @use-case:end daemon.singleness.a_listener_failure_releases_the_daemon
