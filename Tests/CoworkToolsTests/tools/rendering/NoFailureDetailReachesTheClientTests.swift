import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkFailures
import CoworkMCP
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.the-catalogue-lists-every-failure-type
  @Test
  func `the catalogue lists every failure type and no other`() {
    let catalogued = Set(FailureCatalogue.all.map(\.typeName))

    #expect(catalogued == Set(ExpectedFailureWords.typeNames))
    #expect(FailureCatalogue.all.count == catalogued.count)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.the-catalogue-lists-every-failure-type

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.every-case-has-its-word
  @Test(arguments: ExpectedFailureWords.typeNames)
  func `every case says the word listed for it`(typeName: String) throws {
    let expected = try #require(ExpectedFailureWords.all[typeName])
    let samples = try samples(of: typeName, detail: "detail")

    #expect(Set(samples.map(\.caseName)) == Set(expected.keys))
    for sample in samples {
      let listed = try #require(expected[sample.caseName], "\(typeName).\(sample.caseName)")
      #expect(sample.readBack == sample.caseName, "\(typeName).\(sample.caseName)")
      #expect(sample.failure.word.text == listed.word, "\(typeName).\(sample.caseName)")
      #expect(sample.failure.word.kind == listed.kind, "\(typeName).\(sample.caseName)")
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.every-case-has-its-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-hostile-detail-stays-in-the-detail
  @Test(arguments: ExpectedFailureWords.typeNames)
  func `a hostile detail stays in the detail and is written escaped on one line`(
    typeName: String,
  ) throws {
    let expected = try #require(ExpectedFailureWords.all[typeName])

    for sample in try samples(of: typeName, detail: Self.hostile) {
      let named = "\(typeName).\(sample.caseName)"
      let line = FailureLine.of(sample.failure)
      #expect(!line.contains("\n") && !line.contains("\u{1B}"), "\(named)")
      #expect(sample.failure.subject?.contains(Self.hostile) != true, "\(named)")
      if try #require(expected[sample.caseName], "\(named)").holdsText {
        #expect(sample.failure.detail?.contains(Self.hostile) == true, "\(named)")
        #expect(line.contains(HostileScalars.escaping(Self.hostile)), "\(named)")
      }
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-hostile-detail-stays-in-the-detail

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-raw-valued-word-is-its-raw-value
  @Test
  func `a failure whose raw value is its word says that raw value`() throws {
    for sample in try samples(of: "RoleFailure", detail: "detail") {
      #expect(sample.failure.word.text == (sample.failure as any Error as? RoleFailure)?.rawValue)
    }
    for sample in try samples(of: "RouteFailure", detail: "detail") {
      #expect(sample.failure.word.text == (sample.failure as any Error as? RouteFailure)?.rawValue)
    }
    for sample in try samples(of: "BackendFailure", detail: "detail") {
      #expect(sample.failure.word.text == (sample.failure as any Error as? BackendFailure)?
        .rawValue)
    }
    for sample in try samples(of: "SessionDriverFailure", detail: "detail") {
      let driver = sample.failure as any Error as? SessionDriverFailure
      #expect(sample.failure.word.text == driver?.rawValue)
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-raw-valued-word-is-its-raw-value

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-passing-wrapper-forwards-the-inner-failure
  @Test
  func `a conversation storage failure says the store's word, subject and detail`() throws {
    let inner = RecordStoreFailure.unreadable(SampleSubjects.dispatch, Self.hostile)

    try expectForwarded(ConversationFailure.storage(inner), inner)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-passing-wrapper-forwards-the-inner-failure

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-engine-wrapper-forwards-the-inner-failure
  @Test
  func `a ledger, launch or environment pass-through says its inner failure's word`() throws {
    let stored = RecordStoreFailure.unwritable(SampleSubjects.dispatch, Self.hostile)
    let credential = CredentialSourceFault.unreadable(path: Self.hostile, reason: "denied")
    let environment = EnvironmentRefusal.invalidVariable(variable: Self.hostile)
    let servers = ToolServerRefusal.notDeclared(Self.hostile)
    let spawn = SpawnFailure.failed(Self.hostile)
    let route = RouteFailure.modelNotAllowed(row: "r", model: Self.hostile, allowed: [])
    let plan = PlanRefusal.executableNotAbsolute(Self.hostile)

    try expectForwarded(LedgerFailure.storage(stored), stored)
    try expectForwarded(EnvironmentRefusal.credentialSource(credential), credential)
    try expectForwarded(LaunchRefusal.invocation(.emptyTask), InvocationRefusal.emptyTask)
    try expectForwarded(LaunchRefusal.environment(environment), environment)
    try expectForwarded(LaunchRefusal.toolServers(servers), servers)
    try expectForwarded(LaunchRefusal.spawn(spawn), spawn)
    try expectForwarded(LaunchRefusal.choice(.route(route)), route)
    try expectForwarded(LaunchRefusal.choice(.plan(plan)), plan)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-engine-wrapper-forwards-the-inner-failure

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-staged-wrapper-keeps-its-own-word
  @Test
  func `a settlement fault keeps its own word and carries the inner word and detail`() throws {
    let stored = RecordStoreFailure.unreadable(SampleSubjects.dispatch, Self.hostile)
    let output = OutputStoreFailure.unwritable(SampleSubjects.dispatch, Self.hostile)
    try expectStaged(SettlementFault.ending(stored), "settlement.ending_unrecorded", stored)
    try expectStaged(SettlementFault.output(output), "settlement.output_unsealed", output)
    try expectStaged(
      SettlementFault.completion(stored),
      "settlement.completion_unrecorded",
      stored,
    )
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-staged-wrapper-keeps-its-own-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.hostile-detail-never-arrives
  @Test(arguments: FailureCatalogue.all.map(\.typeName))
  func `no byte of a hostile detail leaves by any way an answer leaves`(
    typeName: String,
  ) async throws {
    for sample in try samples(of: typeName, detail: Self.hostile) {
      let named = "\(typeName).\(sample.caseName)"
      let spoken = sample.failure.said.spoken

      let thrown = await Self.everyAnswer(from: MockFailingDaemon(throwing: sample.failure))
      let said = await Self.everyAnswer(
        from: MockFailingDaemon(answering: .failed(sample.failure.said)),
      )

      for text in thrown.texts + said.texts {
        Self.expectNoDetail(in: text, named)
      }
      #expect(thrown.tools.allSatisfy { $0 == spoken }, "\(named): \(thrown.tools)")
      #expect(said.tools.allSatisfy { $0 == spoken }, "\(named): \(said.tools)")
      #expect(thrown.stop == spoken && said.stop == spoken, "\(named)")
      let word = sample.failure.word.text
      #expect(
        (thrown.resources + said.resources).allSatisfy {
          $0.contains(word) || $0 == "-32002 No such transcript"
        },
        "\(named): \(thrown.resources) \(said.resources)",
      )
      if let detail = sample.failure.detail {
        let escaped = HostileScalars.escaping(detail)
        #expect(thrown.reported.contains { $0.contains(escaped) }, "\(named)")
      }
      #expect(said.reported.isEmpty, "\(named): the daemon wrote it down already")
    }
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.hostile-detail-never-arrives

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-error-with-no-word-is-unworded
  @Test
  func `an error with no word is answered failure.unworded, never by its description`() async {
    let answers = await Self.everyAnswer(
      from: MockFailingDaemon(throwing: HostileError(description: Self.hostile)),
    )

    for text in answers.texts {
      Self.expectNoDetail(in: text, "an unworded error")
    }
    #expect(answers.tools.allSatisfy { $0 == "fault: failure.unworded" }, "\(answers.tools)")
    #expect(answers.stop == "fault: failure.unworded")
    #expect(answers.reported.contains { $0.contains(HostileScalars.escaping(Self.hostile)) })
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-error-with-no-word-is-unworded

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-missing-worker-identity-has-one-owner
  @Test
  func `one failure type alone says a worker's identity is missing`() {
    let owners = FailureCatalogue.all.filter { catalogued in
      catalogued.samples(detail: "detail").contains {
        $0.failure.word.text == "worker.identity_missing"
      }
    }

    #expect(owners.map(\.typeName) == ["SessionFailure"])
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-missing-worker-identity-has-one-owner

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-worker-tool-without-its-identity-says-the-owners-word
  @Test(arguments: ["tell_parent", "ask_parent", "finish"])
  func `a worker's tool with no identity says the owner's word and nothing after it`(
    name: String,
  ) async throws {
    let failures = MemoryFailureReporter()
    let daemon = MemoryToolDaemon()
    let tool = try #require(
      childTools(daemon: daemon, environment: [:], failures: failures).first { $0.name == name },
    )

    let answer = await tool.call(arguments: Self.childArguments[name] ?? [:])

    #expect(answer.value["content"][0]["text"].string
      == SessionFailure.workerIdentityMissing.said.spoken)
    #expect(await daemon.recordedAsks.isEmpty)
    #expect(await failures.lines.contains {
      $0.hasPrefix("cowork: notice worker.identity_missing ") && $0.contains("COWORK_DISPATCH_ID")
    })
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-worker-tool-without-its-identity-says-the-owners-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-cancelled-call-says-task-cancelled
  @Test
  func `a call cancelled mid-ask says task.cancelled and writes nothing down`() async {
    let answers = await Self.everyAnswer(from: MockFailingDaemon(throwing: CancellationError()))

    #expect(answers.tools.allSatisfy { $0 == "refused: task.cancelled" }, "\(answers.tools)")
    #expect(answers.stop == "refused: task.cancelled")
    #expect(answers.resources.allSatisfy { $0 == "-32603 refused: task.cancelled" })
    #expect(answers.reported.isEmpty)
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-cancelled-call-says-task-cancelled
}

private extension NoFailureDetailReachesTheClientTests {
  static let hostile = "/home/someone/.cowork/records/x CoworkRecords.RecordStoreFailure "
    + "\u{1B}[31m\nsecond line"

  /// Pieces of the detail that survive JSON's own escaping: a leaked escape
  /// or newline would arrive spelled by JSON, so the text around them is what
  /// is looked for.
  static let fragments = [
    "/home/someone",
    "CoworkRecords.RecordStoreFailure",
    "second line",
    "[31m",
  ]

  static let task = "YW5vdGhlci1ob3N0LXRhc2s"

  /// Arguments each worker tool would accept, so only its missing identity
  /// can refuse it.
  static let childArguments: [String: JSON] = [
    "tell_parent": ["level": "info", "message": "hello"],
    "ask_parent": ["question": "Which file?"],
    "finish": ["outcome": "succeeded", "summary": "done", "deliverables": []],
  ]

  /// An error that has no word, whose description is the hostile text.
  struct HostileError: Error, CustomStringConvertible {
    let description: String
  }

  /// What a client received from `daemon` by every way an answer leaves.
  struct Answers {
    /// Each tool result's text.
    var tools: [String] = []
    /// What tasks/cancel refused with.
    var stop: String?
    /// Each resource read's error, its code and message.
    var resources: [String] = []
    /// Every byte the client was sent, one text per answer.
    var texts: [String] = []
    /// What the session wrote to its own log.
    var reported: [String] = []
  }

  static func everyAnswer(from daemon: MockFailingDaemon) async -> Answers {
    let failures = MemoryFailureReporter()
    var answers = Answers()

    for result in await toolResults(from: daemon, failures: failures) {
      answers.tools.append(result.value["content"][0]["text"].string ?? "")
      answers.texts.append(text(result.value))
    }
    let resources = TranscriptResources(
      daemon: daemon,
      session: "s",
      tasks: TaskNoteResolver(daemon: daemon),
      failures: failures,
    )
    for uri in ["cowork://dispatch/\(ToolsRig.id)/stdout", "cowork://dispatch/\(task)/stdout"] {
      do {
        try await answers.texts.append(text(resources.read(uri: .string(uri))))
      } catch {
        answers.resources.append("\(error.code) \(error.message)")
        answers.texts.append("\(error.code) \(error.message)")
      }
    }
    let session = ToolSession(
      daemon: daemon,
      hello: ToolsRig.hello,
      acknowledgingRenderedMessages: false,
      resolvingTasks: TaskNoteResolver(daemon: daemon),
      failures: failures,
    )
    if case let .refused(words) = await session.stopWork(watchedBy: task) {
      answers.stop = words
      answers.texts.append(words)
    }
    switch await session.watchedTask(task) {
    case let .ended(value, _), let .unreachable(value): answers.texts.append(text(value))
    default: break
    }
    answers.reported = await failures.lines
    return answers
  }

  /// A read, a write, a task-addressed call and a launch admitted as a task,
  /// each through its real tool.
  static func toolResults(
    from daemon: MockFailingDaemon,
    failures: MemoryFailureReporter,
  ) async -> [ToolResult] {
    let reads = readTools(daemon: daemon, session: "s", failures: failures)
    let writes = writeTools(daemon: daemon, session: "s", failures: failures)
    let addressed = TaskAddressing.accepting(
      reads,
      resolver: TaskNoteResolver(daemon: daemon),
      failures: failures,
    )
    let calls: [(any ToolHandling, JSON)] = [
      (tool("dispatch_status", in: reads), ["id": .string(ToolsRig.id)]),
      (tool("dispatch_cancel", in: writes), ["id": .string(ToolsRig.id)]),
      (tool("dispatch_status", in: addressed), ["id": .string(task)]),
    ]
    var results: [ToolResult] = []
    for (handler, arguments) in calls {
      await results.append(handler.call(arguments: arguments))
    }
    if let start = tool("dispatch_start", in: writes) as? any TaskAdmitting,
       case let .answered(result) = await start.admit(arguments: [
         "backend": "c", "task": "Work", "intent": "Walk a failure", "workspace": .null,
       ])
    {
      results.append(result)
    } else {
      results.append(ToolFailure(.toolUnknown, "the launch was not answered").result)
    }
    return results
  }

  static func tool(
    _ name: String,
    in handlers: [any ToolHandling],
  ) -> any ToolHandling {
    handlers.first { $0.name == name } ?? handlers[0]
  }

  static func text(_ value: JSON) -> String {
    (try? value.bytes()).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  static func expectNoDetail(
    in text: String,
    _ named: String,
  ) {
    for fragment in fragments {
      #expect(!text.contains(fragment), "\(named) carries \(fragment): \(text)")
    }
  }

  func samples(
    of typeName: String,
    detail: String,
  ) throws -> [FailureSample] {
    let catalogued = try #require(
      FailureCatalogue.all.first { $0.typeName == typeName },
      "\(typeName) is not in the catalogue",
    )
    return catalogued.samples(detail: detail)
  }

  /// Every type a file under `sources` declares or extends as FailureNaming,
  /// by the name the catalogue gives it: `Outer.Inner` for a nested one.
  func expectForwarded(
    _ wrapper: any Error,
    _ inner: any Error,
  ) throws {
    let outer = try #require(wrapper as? any FailureNaming)
    let wrapped = try #require(inner as? any FailureNaming)

    #expect(outer.word == wrapped.word)
    #expect(outer.subject == wrapped.subject)
    #expect(outer.detail == wrapped.detail)
  }

  func expectStaged(
    _ wrapper: any Error,
    _ word: String,
    _ inner: any Error,
  ) throws {
    let fault = try #require(wrapper as? any FailureNaming)
    let wrapped = try #require(inner as? any FailureNaming)

    #expect(fault.word.text == word)
    #expect(fault.word.kind == .fault)
    #expect(fault.subject == wrapped.subject)
    #expect(fault.detail?.contains(wrapped.word.text) == true)
    #expect(fault.detail?.contains(Self.hostile) == true)
  }
}
