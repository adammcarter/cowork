import CoworkContract
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Asked before this session's build is even looked at. A daemon that went on
/// serving same-build sessions while draining would extend its own drain
/// indefinitely — every new session's work is another dispatch the new build
/// has to wait for — and the whole point of retiring is that it ends.
@Suite("daemon.admission.retiring-is-answered-first", .timeLimit(.minutes(1)))
struct RetiringIsAnsweredFirstTests {
  enum Caller: CaseIterable, CustomTestStringConvertible {
    case sameBuild
    case aDifferentBuild
    case aDifferentRecordsRoot

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:daemon.admission.retiring-is-answered-first#unit-tests.everybody-is-told-the-daemon-is-retiring-whatever-else-is-wrong-with-them
  @Test(arguments: Caller.allCases)
  func `everybody is told the daemon is retiring, whatever else is wrong with them`(
    caller: Caller,
  ) async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    await stage.daemon.attachments.retire(because: "a newer cowork is installed")

    let session = await stage.attach(Self.hello(caller, on: stage))
    await session.greeted()

    #expect(await session.greeting == .retiring(reason: "a newer cowork is installed"))
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.retiring-is-answered-first#unit-tests.everybody-is-told-the-daemon-is-retiring-whatever-else-is-wrong-with-them

  // @use-case:daemon.admission.retiring-is-answered-first#unit-tests.a-retiring-daemon-takes-no-new-work
  @Test func `a retiring daemon takes no new work`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await stage.daemon.attachments.retire(because: "a newer cowork is installed")

    await session.ask(.start(stage.request(1), row: "c"))
    // The start is refused by name on the connection, and nothing after it.
    try #require(await session.until { $0.greetings.count == 2 })

    #expect(await session.greeting == .refused(
      message: "cowork launch refused: daemon.retiring",
      status: 75,
    ))
    #expect(await stage.daemon.attachments.liveCount == 0)
    #expect(await stage.spawner.specs.isEmpty)
    #expect(try await stage.records.list().isEmpty, "nothing was even recorded")
    await stage.stop(running)
  }
  // @use-case:end daemon.admission.retiring-is-answered-first#unit-tests.a-retiring-daemon-takes-no-new-work
}

// MARK: - Helpers

private extension RetiringIsAnsweredFirstTests {
  static func hello(_ caller: Caller, on stage: DaemonStage) -> SessionHello {
    switch caller {
    case .sameBuild:
      stage.hello()
    case .aDifferentBuild:
      stage.hello(build: "sha-something-else")
    case .aDifferentRecordsRoot:
      stage.hello(recordsPath: "/somewhere/else")
    }
  }
}
