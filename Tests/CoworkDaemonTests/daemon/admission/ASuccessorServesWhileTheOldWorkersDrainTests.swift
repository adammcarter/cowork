import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.admission.a-successor-serves-while-the-old-workers-drain", .timeLimit(.minutes(1)))
struct ASuccessorServesWhileTheOldWorkersDrainTests {
  // @use-case:daemon.admission.a-successor-serves-while-the-old-workers-drain#unit-tests.repeated-socket-takeovers
  @Test(.soak, arguments: 0 ..< 10)
  func `repeated socket takeovers`(iteration: Int) async throws {
    _ = iteration
    try await `two real listeners hand over while a worker remains live`()
  }

  // @use-case:end daemon.admission.a-successor-serves-while-the-old-workers-drain#unit-tests.repeated-socket-takeovers

  // @use-case:daemon.admission.a-successor-serves-while-the-old-workers-drain#unit-tests.two-real-listeners-hand-over-while-a-worker-remains-live
  @Test func `two real listeners hand over while a worker remains live`() async throws {
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records").path()
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    let launches = MockControlledLaunchers(records: stage.records)
    let oldJournal = DaemonJournal()
    let old = try socketRig(stage, root: root, journal: oldJournal, launchers: launches)
    let (one, oldDeparture) = old.start()
    await oldJournal.reached(MockJournalledListener.took)
    let caller = try Caller(connectingTo: address)
    try await caller.say(StatedHello.line(stage.hello(recordsPath: root)))
    #expect(await caller.nextGreeting()?.plainWords.contains("serving") == true)
    try await caller.say(WireCoder().encode(SessionAsk.start(stage.request(1), row: "c")) + [10])
    try #require(await launches.until { $0.handles.count == 1 })
    let upgrader = try Caller(connectingTo: address)
    try await upgrader.say(StatedHello.line(stage.hello(recordsPath: root, build: "new-build")))
    #expect(await upgrader.nextGreeting()?.plainWords.contains("retiring") == true)
    let successorJournal = DaemonJournal()
    let successor = try socketRig(stage, root: root, journal: successorJournal, build: "new-build")
    let (two, _) = successor.start()
    // The successor binds on a task of its own: the take is the signal, and a
    // successor that never takes the address is a test ended by its time limit.
    await successorJournal.reached(MockJournalledListener.took)
    let connected = try Caller(connectingTo: address)
    try await connected.say(StatedHello.line(stage.hello(recordsPath: root, build: "new-build")))
    #expect(await connected.nextGreeting()?.plainWords.contains("serving") == true)
    connected.hangUp()
    #expect(await oldDeparture.hasGone == false)
    let third = DaemonRig(stage: stage, recordsPath: root, locking: FileLock())
    #expect(await third.daemon.run() == .alreadyServed)
    try await caller.say(WireCoder().encode(SessionAsk.start(stage.request(2), row: "c")) + [10])
    #expect(await caller.nextGreeting()?.plainWords.contains("retiring") == true)
    await successor.stop(two)
    let handle = try #require(await launches.handles.first)
    #expect(await handle.cancelled == false)
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending == nil)
    await handle.finish()
    try #require(await old.held.holds(exactly: 0))
    // The old daemon's retirement watch is the one sleeper left on the dial.
    await stage.clock.advance(by: .seconds(2), onceParked: 1)
    try #require(await oldDeparture.until { $0.hasGone })
    if case .retired = await one.value {} else {
      Issue.record("old daemon must retire")
    }
    caller.hangUp()
    upgrader.hangUp()
  }

  // @use-case:end daemon.admission.a-successor-serves-while-the-old-workers-drain#unit-tests.two-real-listeners-hand-over-while-a-worker-remains-live

  // @use-case:daemon.admission.a-successor-serves-while-the-old-workers-drain#unit-tests.a-successor-takes-the-socket-without-taking-the-draining-workers
  @Test func `a successor takes the socket without taking the draining workers`() async throws {
    let stage = try DaemonStage()
    let root = stage.root.url.appending(path: "records").path()
    let launches = MockControlledLaunchers(records: stage.records)
    let old = DaemonRig(
      stage: stage,
      recordsPath: root,
      locking: FileLock(),
      launchers: launches,
      naming: MockNamedBuilds([DaemonStage.ownPath: "new-build"]),
    )
    let (one, oldDeparture) = old.start()
    let session = await old.attach()
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await launches.until { $0.handles.count == 1 })
    let upgrade = MemorySession(saying: stage.hello(recordsPath: root, build: "new-build"))
    await old.acceptor.hand(upgrade)
    await upgrade.greeted()
    let successor = DaemonRig(
      stage: stage,
      recordsPath: root,
      locking: FileLock(),
      build: "new-build",
    )
    let (two, departed) = successor.start()
    let attached = await successor.attach()
    await attached.greeted()
    #expect(await departed.hasGone == false, "successor serves while old is live")
    #expect(await oldDeparture.hasGone == false)
    #expect(await successor.daemon.attachments.liveCount == 0, "held draining records are skipped")
    await successor.stop(two)
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending == nil)
    let handle = try #require(await launches.handles.first)
    #expect(await handle.cancelled == false)
    await handle.finish()
    try #require(await old.held.holds(exactly: 0))
    #expect(await old.daemon.attachments.liveCount == 0)
    stage.clock.advance(by: .seconds(2))
    await old.stop(one)
    await session.hangUp()
    await attached.hangUp()
  }
  // @use-case:end daemon.admission.a-successor-serves-while-the-old-workers-drain#unit-tests.a-successor-takes-the-socket-without-taking-the-draining-workers
}

private extension ASuccessorServesWhileTheOldWorkersDrainTests {
  func socketRig(
    _ stage: DaemonStage,
    root: String,
    journal: DaemonJournal,
    launchers: (any LauncherMaking)? = nil,
    build: String = DaemonStage.build,
  ) throws -> DaemonRig {
    let address = try SocketAddress(forConfigurationAt: stage.configurationPath)
    return DaemonRig(
      stage: stage,
      recordsPath: root,
      locking: FileLock(),
      accepting: SocketAcceptor(
        at: address,
        over: MockJournalledListener(over: UnixListener(clock: stage.clock), journal: journal),
      ),
      launchers: launchers,
      build: build,
      naming: MockNamedBuilds([DaemonStage.ownPath: "new-build"]),
    )
  }
}
