import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("registry.cross-process.a-failure-crosses-as-a-word-and-an-id")
struct AFailureCrossesAsAWordAndAnIdTests {
  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.golden
  @Test(arguments: FailureCatalogue.all.map(\.typeName))
  func `the answer line holds whose it is, the word and the id, and nothing of the detail`(
    typeName: String,
  ) async throws {
    let catalogued = try #require(FailureCatalogue.all.first { $0.typeName == typeName })

    for sample in catalogued.samples(detail: Self.hostile) {
      let named = "\(typeName).\(sample.caseName)"
      let reporter = MemoryFailureReporter()
      let said = sample.failure.said

      let result = await Speaker(failures: reporter).say(sample.failure)
      let line = try Self.line(SessionAnswer(request: "r", result: result))

      #expect(line.contains(#""word":"\#(said.word.text)""#), "\(named)")
      #expect(line.contains(#""kind":"\#(said.word.kind.rawValue)""#), "\(named)")
      if let id = said.id {
        #expect(line.contains(#""id":"\#(id)""#), "\(named)")
      }
      Self.expectNoDetail(in: line, named)
      let decoded = try WireCoder().decode(SessionAnswer.self, from: line)
      guard case let .failed(back) = decoded.result else {
        Issue.record("\(named) did not cross as a failure")
        continue
      }
      #expect(back == said, "\(named)")
      let written = sample.failure.word.kind == .fault || sample.failure.detail != nil
      #expect(await reporter.lines.count == (written ? 1 : 0), "\(named)")
    }
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.golden

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.bad
  @Test
  func `a record store's text stays on the daemon's stderr, escaped on one line`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(
      stage: stage,
      records: MockReadRefusingRecords(stage.records, saying: Self.hostile),
    )
    let (running, _) = rig.start()
    let session = await rig.attach()
    let id = DaemonStage.id(1)

    await session.ask(.output(request: "r1", id: id, stream: .stdout, offset: nil, limit: 64))
    let answer = try #require(await session.answer(for: "r1"))

    let line = try Self.line(answer)
    Self.expectNoDetail(in: line, "the answer line")
    guard case let .failed(said) = answer.result else {
      Issue.record("not answered as a failure: \(line)")
      await rig.stop(running)
      return
    }
    #expect(said == SaidFailure(word: .fault("unreadable"), id: id.value))
    let written = await rig.failures.lines
    #expect(written.count == 1)
    let logged = try #require(written.first)
    #expect(logged.contains(HostileScalars.escaping(Self.hostile)))
    #expect(logged.contains("unreadable id=\(id.value)"))
    #expect(!logged.contains("\n") && !logged.contains("\u{1B}"))
    await rig.stop(running)
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.bad

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.an-ask-about-an-id-names-it
  @Test(arguments: AskAboutAnID.allCases)
  func `a failure of an ask about a dispatch or a task crosses with that id`(
    ask: AskAboutAnID,
  ) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (running, _) = rig.start()
    let session = await rig.attach()
    try await stage.records.create(stage.leftRunning(2))
    try await stage.output.create(DaemonStage.id(2))

    await session.ask(ask.ask)
    let answer = try #require(await session.answer(for: "r"))

    guard case let .failed(said) = answer.result else {
      Issue.record("\(ask) was not answered as a failure: \(answer.result)")
      await rig.stop(running)
      return
    }
    #expect(said.word.text == ask.word, "\(ask)")
    #expect(said.id == ask.id, "\(ask)")
    await rig.stop(running)
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.an-ask-about-an-id-names-it

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.a-listing-refusal-is-written-once
  @Test
  func `a record a listing cannot read is written down once, however many pages cross`(
  ) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (running, _) = rig.start()
    let session = await rig.attach()
    // Served, so inheritance has read the inventory before it turns unreadable.
    await session.greeted()
    try await stage.records.create(stage.leftRunning(1))
    try await stage.records.create(stage.leftRunning(2))
    let unreadable = DaemonStage.id(3)
    await stage.records.records.refuseInventory([.unreadable(unreadable, Self.hostile)])

    let first = try await Self.listed(on: session, request: "first", token: nil, offset: nil)
    let second = try await Self.listed(
      on: session,
      request: "second",
      token: first.token,
      offset: first.next,
    )
    _ = try await Self.listed(on: session, request: "again", token: nil, offset: nil)

    #expect(first.refusals.map(\.id) == [unreadable.value])
    #expect(second.refusals == first.refusals, "every page still names the refusal")
    let written = await stage.failures.lines.filter { $0.contains("id=" + unreadable.value) }
    #expect(written.count == 2, "once for each snapshot: the paged listing's and a fresh one's")
    await rig.stop(running)
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.a-listing-refusal-is-written-once

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.stress
  @Test
  func `many failing asks at once are each answered with their own word and line`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(
      stage: stage,
      records: MockReadRefusingRecords(stage.records, saying: Self.hostile),
    )
    let (running, _) = rig.start()
    let ids = (1 ... Self.asks).map(DaemonStage.id)

    let answers = await withTaskGroup(of: (DispatchID, SessionAnswer?).self) { group in
      for id in ids {
        group.addTask {
          let session = await rig.attach()
          await session.ask(.output(
            request: id.value,
            id: id,
            stream: .stdout,
            offset: nil,
            limit: 1,
          ))
          return await (id, session.answer(for: id.value))
        }
      }
      return await group.reduce(into: [(DispatchID, SessionAnswer?)]()) { $0.append($1) }
    }

    #expect(answers.count == ids.count)
    for (id, answer) in answers {
      guard case let .failed(said) = answer?.result else {
        Issue.record("\(id.value) was not answered as a failure")
        continue
      }
      #expect(said == SaidFailure(word: .fault("unreadable"), id: id.value))
    }
    let written = await rig.failures.lines
    #expect(written.count == ids.count)
    #expect(written
      .allSatisfy { !$0.contains("\n") && $0.hasPrefix("cowork: error unreadable id=") })
    #expect(ids.allSatisfy { id in written.contains { $0.contains("id=\(id.value) ") } })
    await rig.stop(running)
  }
  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.stress
}

extension AFailureCrossesAsAWordAndAnIdTests {
  /// An ask about one dispatch or one task that the daemon refuses.
  enum AskAboutAnID: CaseIterable, Sendable, CustomStringConvertible {
    case cancelSomeoneElses
    case stopAnUnknownTask
    case noteATaskOnNoDispatch
    case readOutputPastItsEnd
    case askTheConversationOfNoDispatch

    static let task = "dGFzay1hYm91dC1hbi1pZA"

    var ask: SessionAsk {
      switch self {
      case .cancelSomeoneElses:
        .cancelCorrelated(request: "r", id: DaemonStage.id(1))
      case .stopAnUnknownTask:
        .stopTask(request: "r", task: Self.task)
      case .noteATaskOnNoDispatch:
        .noteTask(request: "r", task: Self.task, dispatch: DaemonStage.id(1), watch: .launch)
      case .readOutputPastItsEnd:
        .output(request: "r", id: DaemonStage.id(2), stream: .stdout, offset: 99, limit: 1)
      case .askTheConversationOfNoDispatch:
        .conversationStatus(request: "r", id: DaemonStage.id(1))
      }
    }

    var word: String {
      switch self {
      case .cancelSomeoneElses: "cancel.not_owned"
      case .stopAnUnknownTask: "task.unknown"
      case .noteATaskOnNoDispatch: "task.no_such_dispatch"
      case .readOutputPastItsEnd: "cursor.invalid"
      case .askTheConversationOfNoDispatch: "unknown"
      }
    }

    var id: String {
      switch self {
      case .cancelSomeoneElses, .askTheConversationOfNoDispatch: DaemonStage.id(1).value
      case .stopAnUnknownTask, .noteATaskOnNoDispatch: Self.task
      case .readOutputPastItsEnd: DaemonStage.id(2).value
      }
    }

    var description: String {
      word
    }
  }
}

private extension AFailureCrossesAsAWordAndAnIdTests {
  static let asks = 32

  static let hostile = "/Users/someone/.cowork/records/x CoworkRecords.RecordStoreFailure "
    + "\u{1B}[31m\nsecond line"

  /// Pieces of the detail that survive JSON's own escaping: a leaked escape
  /// or newline would arrive spelled by JSON, so the text around them is what
  /// is looked for.
  static let fragments = [
    "/Users/someone",
    "CoworkRecords.RecordStoreFailure",
    "second line",
    "[31m",
  ]

  /// The daemon's say step, as every answering part of the daemon has it.
  struct Speaker: FailureSaying {
    let failures: any FailureReporting
  }

  struct Listed {
    let token: String
    let next: Int?
    let refusals: [SaidFailure]
  }

  static func listed(
    on session: MemorySession,
    request: String,
    token: String?,
    offset: Int?,
  ) async throws -> Listed {
    await session.ask(.list(
      request: request,
      filter: LedgerFilter(),
      token: token,
      offset: offset,
      limit: 1,
    ))
    let answer = try #require(await session.answer(for: request))
    guard case let .listed(token, _, next, refusals) = answer.result else {
      Issue.record("\(request) was not listed: \(answer.result)")
      return Listed(token: "", next: nil, refusals: [])
    }
    return Listed(token: token, next: next, refusals: refusals)
  }

  static func line(_ answer: SessionAnswer) throws -> String {
    try String(decoding: WireCoder().encode(answer), as: UTF8.self)
  }

  static func expectNoDetail(
    in line: String,
    _ named: String,
  ) {
    for fragment in fragments {
      #expect(!line.contains(fragment), "\(named) carries \(fragment)")
    }
  }
}
