import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite(
  "daemon.sessions.disconnected-sessions-are-forgotten-after-the-last-dispatch",
  .timeLimit(.minutes(1)),
)
struct DisconnectedSessionsAreForgottenAfterTheLastDispatchTests {
  // @use-case:daemon.sessions.disconnected-sessions-are-forgotten-after-the-last-dispatch#unit-tests.a-disconnected-hello-lives-only-as-long-as-its-dispatches
  @Test(arguments: [0, 1, 3])
  func `a disconnected hello lives only as long as its dispatches`(_ count: Int) async throws {
    let stage = try DaemonStage()
    let task = stage.start()
    let hello = stage.hello(environment: ["LARGE": String(repeating: "x", count: 65536)])
    let session = await stage.attach(hello)
    await session.greeted()
    for number in 0 ..< count {
      await session.ask(.start(stage.request(number + 1), row: "c"))
    }
    try #require(await stage.spawner.until { $0.handles.count == count })
    await session.hangUp()
    // The connection is closed only after the daemon has let the session go.
    try #require(await session.until { $0.closes == 1 })
    if count > 0 {
      #expect(await stage.daemon.attachments.said(by: "s_one") == hello)
      let again = await stage.attach(hello)
      await again.greeted()
      #expect(await again.greeting == .serving(
        notes: [], resuming: (1 ... count).map(DaemonStage.id).sorted { $0.value < $1.value },
      ))
      await again.hangUp()
      try #require(await again.until { $0.closes == 1 })
      for index in 0 ..< count {
        await stage.finish(index)
      }
      // The hello is forgotten in the same turn the last dispatch is let go.
      try #require(await stage.held.holds(exactly: 0))
    }
    #expect(await stage.daemon.attachments.said(by: "s_one") == nil)
    await stage.stop(task)
  }

  // @use-case:end daemon.sessions.disconnected-sessions-are-forgotten-after-the-last-dispatch#unit-tests.a-disconnected-hello-lives-only-as-long-as-its-dispatches

  // @use-case:daemon.sessions.disconnected-sessions-are-forgotten-after-the-last-dispatch#unit-tests.one-hangup-does-not-forget-another-connection-of-the-same-session
  @Test func `one hangup does not forget another connection of the same session`() async throws {
    let stage = try DaemonStage()
    let task = stage.start()
    let hello = stage.hello()
    let first = await stage.attach(hello)
    let second = await stage.attach(hello)
    await first.greeted()
    await second.greeted()
    await first.hangUp()
    try #require(await first.until { $0.closes == 1 })
    #expect(await stage.daemon.attachments.said(by: "s_one") == hello)
    await second.hangUp()
    try #require(await second.until { $0.closes == 1 })
    #expect(await stage.daemon.attachments.said(by: "s_one") == nil)
    await stage.stop(task)
  }
  // @use-case:end daemon.sessions.disconnected-sessions-are-forgotten-after-the-last-dispatch#unit-tests.one-hangup-does-not-forget-another-connection-of-the-same-session
}
