import CoworkContract
import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite(
  "conversations.wire.conversation-commands-cross-the-daemon-surface",
  .timeLimit(.minutes(1)),
)
struct ConversationCommandsCrossTheDaemonSurfaceTests {
  // @use-case:conversations.wire.conversation-commands-cross-the-daemon-surface#unit-tests.wire-round-trip
  @Test func `wire round trip`() throws {
    let id = RecordStage.mint()
    let ask = SessionAsk.conversation(request: "q", id: id, command: .ask("hello"))
    let decoded = try WireCoder().decode(
      SessionAsk.self,
      from: String(decoding: WireCoder().encode(ask), as: UTF8.self),
    )
    guard case let .conversation(request, decodedID, command) = decoded else {
      Issue.record("wrong verb")
      return
    }
    #expect(request == "q")
    #expect(decodedID == id)
    #expect(command == .ask("hello"))
  }

  // @use-case:end conversations.wire.conversation-commands-cross-the-daemon-surface#unit-tests.wire-round-trip

  // @use-case:conversations.wire.conversation-commands-cross-the-daemon-surface#unit-tests.daemon-answer
  @Test func `daemon answer`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    try #require(await !session.greetings.isEmpty)
    let id = RecordStage.mint()
    await session.ask(.conversation(request: "unknown", id: id, command: .ask("question")))
    let answer = await session.answer(for: "unknown")
    let said: SaidFailure? = if case let .failed(said)? = answer?.result {
      said
    } else {
      nil
    }
    #expect(said?.word == ConversationFailure.unknown.word, "missing named conversation refusal")
    await session.hangUp()
    await rig.stop(task)
  }

  // @use-case:end conversations.wire.conversation-commands-cross-the-daemon-surface#unit-tests.daemon-answer

  // @use-case:conversations.wire.conversation-commands-cross-the-daemon-surface#unit-tests.daemon-journal-and-follow-up
  @Test func `daemon journal and follow up`() async throws {
    let stage = try DaemonStage()
    let launchers = MockControlledLaunchers(records: stage.records)
    let rig = DaemonRig(stage: stage, launchers: launchers)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    try #require(await !session.greetings.isEmpty)
    let id = RecordStage.mint()
    try await stage.records.create(RecordStage.record(id))
    await session.ask(.conversation(request: "q", id: id, command: .ask("hello")))
    let asked = await session.answer(for: "q")
    if case let .conversation(journal)? = asked?.result {
      #expect(journal.pending?.text == "hello")
    } else {
      Issue.record("question was not journalled")
    }
    await session.ask(.conversation(request: "a", id: id, command: .answer(number: 1, text: "yes")))
    _ = await session.answer(for: "a")
    try await stage.records.continueWith("handle", for: id)
    try await stage.records.end(id, with: Ending(state: .succeeded, at: Date()))
    try await stage.records.complete(id, with: Completion(at: Date(), processObserved: true))
    let next = RecordStage.mint(seed: 2)
    await session.ask(.followUp(request: "f", predecessor: id, launch: LaunchRequest(
      id: next,
      intent: "new",
      origin: Origin(session: "wrong"),
      invocation: InvocationRequest(task: "continue"),
    )))
    let followed = await session.answer(for: "f")
    if case let .followedUp(actual)? = followed?.result {
      #expect(actual == next)
    } else {
      Issue.record("followup not launched")
    }
    #expect(await launchers.requests.last?.invocation.resume == "handle")
    #expect(await launchers.requests.last?.origin.session == stage.hello().origin.session)
    await session.hangUp()
    await rig.stop(task)
  }
  // @use-case:end conversations.wire.conversation-commands-cross-the-daemon-surface#unit-tests.daemon-journal-and-follow-up
}
