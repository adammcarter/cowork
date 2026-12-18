import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A daemon that dies without draining leaves records reading running about
/// workers nobody owns. The next one to take the lock knows nothing else is
/// serving this root, so all of it is its to finish — however many died in
/// between, the first clean departure settles the lot.
@Suite("daemon.departure.a-daemon-that-died-is-reconciled-by-the-next", .timeLimit(.minutes(1)))
struct ADaemonThatDiedIsReconciledByTheNextTests {
  // @use-case:daemon.departure.a-daemon-that-died-is-reconciled-by-the-next#unit-tests.the-next-daemon-takes-on-what-the-last-one-left-and-settles-it-on-the-way-out
  @Test func `the next daemon takes on what the last one left and settles it on the way out`()
    async throws
  {
    let root = MemoryRecordStore()
    let processes = MockProcessTable()
    let died = try DaemonStage(over: root)
    _ = try await MockInheritedWorkers(
      (1 ... 2).map { died.leftRunning($0, session: "s_gone") },
      records: died.records,
      processes: processes,
    )
    // No daemon ran them out: this is exactly what a death leaves behind.

    let next = try DaemonStage(over: root, processes: processes)
    let running = next.start()
    await next.journal.reached("accept")
    #expect(await next.daemon.attachments.liveCount == 2)
    #expect(await next.daemon.attachments.live(for: "s_gone").count == 2)

    #expect(await next.stop(running) == .stopped)

    #expect(await next.stillRunning().isEmpty)
    #expect(try await next.records.uncompleted().isEmpty)
  }

  // @use-case:end daemon.departure.a-daemon-that-died-is-reconciled-by-the-next#unit-tests.the-next-daemon-takes-on-what-the-last-one-left-and-settles-it-on-the-way-out

  // @use-case:daemon.departure.a-daemon-that-died-is-reconciled-by-the-next#unit-tests.however-many-daemons-died-in-between-the-first-clean-departure-settles-all-of-it
  @Test func `however many daemons died in between, the first clean departure settles all of it`()
    async throws
  {
    let root = MemoryRecordStore()
    let processes = MockProcessTable()
    let died = try DaemonStage(over: root)
    _ = try await MockInheritedWorkers(
      (1 ... 3).map { died.leftRunning($0, session: "s_gone") },
      records: died.records,
      processes: processes,
    )

    let last = try DaemonStage(over: root, processes: processes)
    let running = last.start()
    await last.journal.reached("accept")
    #expect(await last.daemon.attachments.liveCount == 3)

    #expect(await last.stop(running) == .stopped)

    #expect(await last.stillRunning().isEmpty)
    #expect(try await last.records.uncompleted().isEmpty)
    #expect(try await last.records.list().count == 3)
  }

  // @use-case:end daemon.departure.a-daemon-that-died-is-reconciled-by-the-next#unit-tests.however-many-daemons-died-in-between-the-first-clean-departure-settles-all-of-it

  // @use-case:daemon.departure.a-daemon-that-died-is-reconciled-by-the-next#unit-tests.work-the-next-daemon-starts-of-its-own-is-settled-beside-what-it-inherited
  @Test func `work the next daemon starts of its own is settled beside what it inherited`()
    async throws
  {
    let root = MemoryRecordStore()
    let processes = MockProcessTable()
    let died = try DaemonStage(over: root)
    _ = try await MockInheritedWorkers(
      [died.leftRunning(9, session: "s_gone")],
      records: died.records,
      processes: processes,
    )

    let next = try DaemonStage(over: root, processes: processes)
    let running = next.start()
    let session = await next.attach(next.hello(session: "s_new"))
    await session.greeted()
    await session.ask(.start(next.request(1), row: "c"))
    try #require(await next.spawned(1))
    #expect(await next.daemon.attachments.liveCount == 2)

    #expect(await next.stop(running) == .stopped)

    #expect(await next.stillRunning().isEmpty)
    #expect(try await next.records.uncompleted().isEmpty)
    #expect(try await next.records.read(DaemonStage.id(9))?.ending?.reason == "cowork was stopped")
    #expect(try await next.records.read(DaemonStage.id(1))?.ending?.reason == "cowork was stopped")
  }
  // @use-case:end daemon.departure.a-daemon-that-died-is-reconciled-by-the-next#unit-tests.work-the-next-daemon-starts-of-its-own-is-settled-beside-what-it-inherited
}
