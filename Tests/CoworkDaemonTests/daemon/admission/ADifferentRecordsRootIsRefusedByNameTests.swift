import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One cowork is one records root. A session expecting a different one is
/// refused BY NAME rather than having its work quietly filed somewhere it will
/// never look for it.
@Suite("daemon.admission.a-different-records-root-is-refused-by-name", .timeLimit(.minutes(1)))
struct ADifferentRecordsRootIsRefusedByNameTests {
  // @use-case:daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.a-session-expecting-another-root-is-refused-and-both-roots-are-named
  @Test(arguments: ["/somewhere/else", "/records/", "", "/RECORDS"])
  func `a session expecting another root is refused, and both roots are named`(
    expecting: String,
  ) async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(recordsPath: expecting))
    await session.greeted()

    guard case let .refused(message, status) = await session.greeting else {
      Issue.record("\(expecting) is not \(DaemonStage.recordsPath) and must be refused")
      return
    }
    #expect(message.contains(DaemonStage.recordsPath))
    #expect(message.contains(expecting) || expecting.isEmpty)
    #expect(message.contains("one cowork is one records root."))
    #expect(status == 78)
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.a-session-expecting-another-root-is-refused-and-both-roots-are-named

  // @use-case:daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.a-refused-session-is-closed-holds-no-work-and-starts-nothing
  @Test func `a refused session is closed, holds no work and starts nothing`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(
      stage.hello(session: "s_elsewhere", recordsPath: "/somewhere/else"),
    )
    try #require(await session.until { $0.closes == 1 })

    // Closing is the last thing the daemon does with a refused connection: its
    // asks are never read, so this one reaches nobody.
    await session.ask(.start(stage.request(1), row: "c"))
    await stage.stop(running)

    #expect(await stage.daemon.attachments.live(for: "s_elsewhere").isEmpty)
    #expect(await stage.spawner.specs.isEmpty)
    #expect(try await stage.records.list().isEmpty)
  }

  // @use-case:end daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.a-refused-session-is-closed-holds-no-work-and-starts-nothing

  // @use-case:daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.the-root-this-daemon-serves-is-served
  @Test func `the root this daemon serves is served`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(recordsPath: DaemonStage.recordsPath))
    await session.greeted()

    #expect(await session.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }
  // @use-case:end daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.the-root-this-daemon-serves-is-served
}
