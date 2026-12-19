import CoworkContract
import CoworkRecords
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// There is no session yet to say anything structured to, so plain words are
/// what a refusal IS rather than a rendering of one. Every way admitting a
/// session can go wrong has to read as a sentence somebody can act on.
@Suite("daemon.admission.a-refusal-is-said-in-plain-words", .timeLimit(.minutes(1)))
struct ARefusalIsSaidInPlainWordsTests {
  static let everyGreeting: [Greeting] = [
    .serving(notes: [], resuming: []),
    .serving(
      notes: [
        "cowork: configuration.unloadable — today's file would not load; "
          + "serving the last configuration that loaded.",
      ],
      resuming: [],
    ),
    .serving(notes: [], resuming: [DaemonStage.id(1)]),
    .serving(notes: [], resuming: [DaemonStage.id(1), DaemonStage.id(2)]),
    .retiring(reason: "a newer cowork is installed"),
    .leaving(reason: "cowork was stopped"),
    .refused(
      message: "cowork is serving /a and this session expects /b — "
        + "one cowork is one records root.",
      status: 78,
    ),
    .refused(
      message: "cowork: this session is a different build (/tmp/cowork) from the cowork "
        + "serving this machine (/usr/local/bin/cowork). Install it, or run it against a "
        + "configuration of its own.",
      status: 78,
    ),
  ]

  // @use-case:daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.every-greeting-reads-as-a-sentence-a-person-can-act-on
  @Test(arguments: everyGreeting)
  func `every greeting reads as a sentence a person can act on`(greeting: Greeting) {
    let said = greeting.plainWords

    #expect(said.count >= 20, "\(said)")
    #expect(said.contains("Optional(") == false, "\(said)")
    #expect(said.contains("Refusal") == false, "\(said)")
    #expect(said.contains("Error") == false, "\(said)")
    #expect(said.hasSuffix("."), "a sentence ends: \(said)")
  }

  // @use-case:end daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.every-greeting-reads-as-a-sentence-a-person-can-act-on

  // @use-case:daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.a-refusal-carries-a-status-a-shell-can-exit-with-and-nothing-else-does
  @Test(arguments: everyGreeting)
  func `a refusal carries a status a shell can exit with, and nothing else does`(
    greeting: Greeting,
  ) {
    switch greeting {
    case .serving, .retiring, .leaving:
      #expect(greeting.exitStatus == nil)
    case .refused:
      #expect((greeting.exitStatus ?? 0) > 0)
    }
  }

  // @use-case:end daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.a-refusal-carries-a-status-a-shell-can-exit-with-and-nothing-else-does

  // @use-case:daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.a-serving-greeting-says-what-work-the-session-will-find
  @Test func `a serving greeting says what work the session will find`() {
    let one = Greeting.serving(notes: [], resuming: [DaemonStage.id(1)])
    let two = Greeting.serving(notes: [], resuming: [DaemonStage.id(1), DaemonStage.id(2)])

    #expect(one.plainWords.contains("1 dispatch running"))
    #expect(two.plainWords.contains("2 dispatches running"))
    #expect(Greeting.serving(notes: [], resuming: []).plainWords.contains("running") == false)
  }

  // @use-case:end daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.a-serving-greeting-says-what-work-the-session-will-find

  // @use-case:daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.a-session-that-hangs-up-before-saying-who-it-is-is-closed-and-never-greeted
  @Test func `a session that hangs up before saying who it is is closed and never greeted`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = MemorySession(.hangsUp)
    await stage.acceptor.hand(session)
    try #require(await session.until { $0.closes == 1 })

    #expect(await session.greetings.isEmpty)
    #expect(await stage.daemon.attachments.liveCount == 0)
    #expect(try await stage.records.list().isEmpty)
    await stage.stop(running)
  }
  // @use-case:end daemon.admission.a-refusal-is-said-in-plain-words#unit-tests.a-session-that-hangs-up-before-saying-who-it-is-is-closed-and-never-greeted
}
