import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One cowork is one records root. A session expecting a different one is
/// refused BY NAME rather than having its work quietly filed somewhere it will
/// never look for it.
@Suite("daemon.admission.a-different-records-root-is-refused-by-name")
struct ADifferentRecordsRootIsRefusedByNameTests {
  // @use-case:daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.a-session-expecting-another-root-is-refused-and-both-roots-are-named
  @Test(arguments: ["/somewhere/else", "/records/", "", "/RECORDS"])
  func `a session expecting another root is refused, and both roots are named`(
    expecting: String,
  ) async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(recordsPath: expecting))
    #expect(await eventually { await session.greeting != nil })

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
    #expect(await eventually { await session.closes == 1 })

    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually(within: .milliseconds(200)) {
      await stage.daemon.attachments.liveCount > 0
    } == false)
    #expect(await stage.daemon.attachments.live(for: "s_elsewhere").isEmpty)
    #expect(try await stage.records.list().isEmpty)
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.a-refused-session-is-closed-holds-no-work-and-starts-nothing

  // @use-case:daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.the-root-this-daemon-serves-is-served
  @Test func `the root this daemon serves is served`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(recordsPath: DaemonStage.recordsPath))
    #expect(await eventually { await session.greeting != nil })

    #expect(await session.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }
  // @use-case:end daemon.admission.a-different-records-root-is-refused-by-name#unit-tests.the-root-this-daemon-serves-is-served
}
