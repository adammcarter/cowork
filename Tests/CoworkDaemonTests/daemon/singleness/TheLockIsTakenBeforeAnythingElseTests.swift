import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The order rule. Every seam is journalled, so "first" is read rather than
/// assumed — none of this is visible in the final state of anything.
@Suite("daemon.singleness.the-lock-is-taken-before-anything-else", .timeLimit(.minutes(1)))
struct TheLockIsTakenBeforeAnythingElseTests {
  // @use-case:daemon.singleness.the-lock-is-taken-before-anything-else#unit-tests.the-lock-comes-before-the-way-in-the-pid-the-configuration-and-adoption
  @Test func `the lock comes before the way in, the pid, the configuration and adoption`()
    async throws
  {
    let stage = try DaemonStage()
    try await stage.records.create(stage.leftRunning(1))
    let running = stage.start()
    await stage.journal.reached("accept")

    #expect(await stage.journal.before("lock", "accept"), "before the way in")
    #expect(await stage.journal.before("lock", "pid"), "before it says it is serving")
    #expect(await stage.journal.before("lock", "configuration"), "before reading the file")
    #expect(await stage.journal.before("lock", "list"), "before adopting anything")
    await stage.stop(running)
  }

  // @use-case:end daemon.singleness.the-lock-is-taken-before-anything-else#unit-tests.the-lock-comes-before-the-way-in-the-pid-the-configuration-and-adoption

  // @use-case:daemon.singleness.the-lock-is-taken-before-anything-else#unit-tests.the-lock-is-taken-for-the-configuration-file-this-daemon-serves
  @Test func `the lock is taken for the configuration file this daemon serves`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    // The lock notes itself once it has been asked.
    await stage.journal.reached("lock")
    try #require(await stage.journal.noted("lock"))
    #expect(await stage.lock.asked == [stage.configurationPath])
    await stage.stop(running)
  }

  // @use-case:end daemon.singleness.the-lock-is-taken-before-anything-else#unit-tests.the-lock-is-taken-for-the-configuration-file-this-daemon-serves

  // @use-case:daemon.singleness.the-lock-is-taken-before-anything-else#unit-tests.a-lock-that-is-refused-leaves-every-other-seam-untouched
  @Test func `a lock that is refused leaves every other seam untouched`() async throws {
    let stage = try DaemonStage()
    await stage.lock.heldByALiveCowork(for: stage.configurationPath)

    let departure = await stage.daemon.run()

    #expect(departure == .alreadyServed)
    #expect(await stage.journal.entries == ["lock"])
    #expect(await stage.detacher.pidPaths.isEmpty)
    #expect(await stage.configuration.reads == 0)
    #expect(await stage.acceptor.releases == 0)
  }
  // @use-case:end daemon.singleness.the-lock-is-taken-before-anything-else#unit-tests.a-lock-that-is-refused-leaves-every-other-seam-untouched
}
