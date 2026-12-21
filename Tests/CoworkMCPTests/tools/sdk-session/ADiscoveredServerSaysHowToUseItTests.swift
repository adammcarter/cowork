import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.a-discovered-server-says-how-to-use-it", .timeLimit(.minutes(1)))
struct ADiscoveredServerSaysHowToUseItTests {
  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.caller-names-its-tools
  @Test(arguments: Self.callerNamed)
  func `a caller's notes name each launch, id, question, output and backend tool`(
    tool: String,
  ) async throws {
    let discovered = await Self.discover(isWorker: false)

    let notes = try Self.notes(of: discovered)
    #expect(Self.names(in: notes).contains(tool))
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.caller-names-its-tools

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.caller-says-tasks-transcripts-and-host-ids
  @Test(arguments: Self.callerSays)
  func `a caller's notes speak of the launch's task, the transcript address and the host's id`(
    fragment: String,
  ) async throws {
    let discovered = await Self.discover(isWorker: false)

    let notes = try Self.notes(of: discovered)
    #expect(notes.lowercased().contains(fragment))
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.caller-says-tasks-transcripts-and-host-ids

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.notes-say-what-they-promise
  @Test(arguments: Self.promised)
  func `each surface's notes say what the use case promises they mean`(
    isWorker: Bool,
    fragment: String,
  ) async throws {
    let discovered = await Self.discover(isWorker: isWorker)

    let notes = try Self.notes(of: discovered)
    #expect(notes.lowercased().contains(fragment))
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.notes-say-what-they-promise

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.worker-names-its-tools
  @Test(arguments: Self.workerNamed)
  func `a worker's notes name each of its three tools`(tool: String) async throws {
    let discovered = await Self.discover(isWorker: true)

    let notes = try Self.notes(of: discovered)
    #expect(Self.names(in: notes).contains(tool))
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.worker-names-its-tools

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.worker-and-caller-name-none-of-the-others-tools
  @Test(arguments: [false, true])
  func `neither surface's notes name a tool of the other`(isWorker: Bool) async throws {
    let discovered = await Self.discover(isWorker: isWorker)

    let notes = try Self.notes(of: discovered)
    let others = isWorker ? Self.callerTools : Self.workerOnly
    #expect(Self.names(in: notes).isDisjoint(with: others))
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.worker-and-caller-name-none-of-the-others-tools

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-same-twice-on-one-session
  @Test(arguments: [false, true])
  func `two discovers on one session answer the same notes`(isWorker: Bool) async throws {
    let discovered = await Self.discover(isWorker: isWorker, times: 2)

    #expect(discovered.notes.count == 2)
    let first = try Self.notes(of: discovered)
    let second = try Self.notes(of: discovered, at: 1)
    #expect(first == second)
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-same-twice-on-one-session

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-same-across-sessions
  @Test(arguments: [false, true])
  func `two sessions of one surface with different labels answer the same notes`(
    isWorker: Bool,
  ) async throws {
    let one = await Self.discover(isWorker: isWorker)
    let other = await Self.discover(isWorker: isWorker, isSecondSession: true)

    let first = try Self.notes(of: one)
    let second = try Self.notes(of: other)
    #expect(first == second)
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-same-across-sessions

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-names-only-listed-tools
  @Test(arguments: [false, true])
  func `every tool the notes name is one the surface lists`(isWorker: Bool) async throws {
    let discovered = await Self.discover(isWorker: isWorker)

    let notes = try Self.notes(of: discovered)
    let named = Self.toolShaped(Self.names(in: notes), isWorker: isWorker)
    #expect(!named.isEmpty, "the notes name at least one tool")
    #expect(!discovered.tools.isEmpty, "the surface lists its tools")
    #expect(named.subtracting(discovered.tools).isEmpty)
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-names-only-listed-tools

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-fits-one-short-screen
  @Test(arguments: [false, true])
  func `the notes are at most 2048 bytes and not empty`(isWorker: Bool) async throws {
    let discovered = await Self.discover(isWorker: isWorker)

    let notes = try Self.notes(of: discovered)
    #expect(!notes.utf8.isEmpty)
    #expect(notes.utf8.count <= 2048)
  }

  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-fits-one-short-screen

  // @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-names-no-host-product
  @Test(arguments: [false, true], ["claude", "codex", "opencode", "cursor"])
  func `the notes name no host product`(isWorker: Bool, product: String) async throws {
    let discovered = await Self.discover(isWorker: isWorker)

    let notes = try Self.notes(of: discovered)
    #expect(!notes.lowercased().contains(product))
  }
  // @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#unit-tests.fixed-names-no-host-product
}

private extension ADiscoveredServerSaysHowToUseItTests {
  /// What one session answered: each discover's instructions, nil where it
  /// carried none; the tools it lists; whether every discover had a result.
  struct Discovered {
    let notes: [String?]
    let tools: Set<String>
    let answered: Bool
  }

  /// The tools a caller's notes must name, each as a whole word.
  static let callerNamed = [
    "dispatch_start",
    "dispatch_reply",
    "dispatch_resume",
    "dispatch_status",
    "dispatch_list",
    "dispatch_output",
    "backend_list",
    "backend_models",
  ]

  /// What a caller's notes must say, matched in lower case: a launch answers
  /// with a task, the transcript address, and that a host's own id is not
  /// cowork's.
  static let callerSays = ["task", "cowork://dispatch/", "host"]

  /// What each surface's notes must mean, as the shortest phrase that says
  /// it, matched in lower case: a caller not to poll dispatch_status, to
  /// answer a question with dispatch_reply, that a host's id is neither of
  /// cowork's; a worker that it is one, given its task by its parent, and
  /// that ask_parent waits for the answer.
  static let promised: [(isWorker: Bool, fragment: String)] = [
    (false, "do not call dispatch_status"),
    (false, "answer it with dispatch_reply"),
    (false, "is neither"),
    (true, "you are a cowork worker"),
    (true, "gave you this task"),
    (true, "waits for the answer"),
  ]

  /// The worker's three tools.
  static let workerNamed = ["tell_parent", "ask_parent", "finish"]

  /// Every tool a caller's session lists.
  static let callerTools: Set<String> = [
    "dispatch_start", "dispatch_resume", "dispatch_reply", "dispatch_finish", "dispatch_cancel",
    "dispatch_output", "dispatch_status", "dispatch_list", "backend_list", "backend_models",
  ]

  /// The worker tools no caller has.
  static let workerOnly: Set<String> = ["tell_parent", "ask_parent"]

  /// A second session's hello: another process under another label.
  static var secondHello: SessionHello {
    SessionHello(
      processID: 456,
      workingDirectory: "/elsewhere",
      environment: ["COWORK_SESSION": "session-two"],
      recordsPath: "/records",
      configurationPath: "/config",
      build: "test",
      executablePath: "/test",
    )
  }

  /// A second worker's dispatch.
  static let secondDispatch = "d_00000000000000000000000002"

  /// The instructions the `index`th discover answered with, once every
  /// discover was answered with a result: a test that fails here fails
  /// because the notes are missing, not because discover was refused.
  static func notes(
    of discovered: Discovered,
    at index: Int = 0,
    sourceLocation: SourceLocation = #_sourceLocation,
  ) throws -> String {
    try #require(
      discovered.answered,
      "server/discover answered with a result",
      sourceLocation: sourceLocation,
    )
    let notes = try #require(
      discovered.notes.dropFirst(index).first,
      sourceLocation: sourceLocation,
    )
    return try #require(
      notes,
      "the discover result carries instructions",
      sourceLocation: sourceLocation,
    )
  }

  /// The whole words of `text`: runs of letters, digits and underscores, so
  /// `finish` is not found inside `dispatch_finish`.
  static func names(in text: String) -> Set<String> {
    Set(text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
  }

  /// The words shaped like one of cowork's tool names: `dispatch_…`,
  /// `backend_…`, `…_parent`, and on a worker's surface the bare word
  /// `finish`, which a caller's notes may use as a plain verb.
  static func toolShaped(_ words: Set<String>, isWorker: Bool) -> Set<String> {
    words.filter {
      $0.hasPrefix("dispatch_") || $0.hasPrefix("backend_") || $0.hasSuffix("_parent")
        || (isWorker && $0 == "finish")
    }
  }

  /// Serves one session of the surface with its whole registry, sends
  /// server/discover `times` times, then tools/list, and hangs up. `notes`
  /// holds each discover's instructions, nil where it carried none;
  /// `answered` says every discover was answered with a result.
  static func discover(
    isWorker: Bool,
    times: Int = 1,
    isSecondSession: Bool = false,
  ) async -> Discovered {
    isWorker
      ? await worker(times: times, isSecondSession: isSecondSession)
      : await caller(times: times, isSecondSession: isSecondSession)
  }

  static func caller(
    times: Int,
    isSecondSession: Bool,
  ) async -> Discovered {
    let daemon = MockTaskDaemon()
    let clock = ManualClock()
    let hello = isSecondSession ? secondHello : ToolsRig.hello
    let session = hello.origin.session
    let rig = ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
      hello: hello,
    )
    var notes: [String?] = []
    var answered = true
    for _ in 0 ..< times {
      let result = await rig.request("server/discover")["result"]
      answered = answered && result["capabilities"] != .null
      notes.append(result["instructions"].string)
    }
    let tools = await rig.request("tools/list")["result"]["tools"]
    await rig.close()
    return Discovered(
      notes: notes,
      tools: Set(tools.array?.compactMap { $0["name"].string } ?? []),
      answered: answered,
    )
  }

  static func worker(
    times: Int,
    isSecondSession: Bool,
  ) async -> Discovered {
    let rig = isSecondSession
      ? WorkerRig(
        custom: childTools(
          daemon: MemoryToolDaemon(),
          environment: ["COWORK_DISPATCH_ID": secondDispatch],
          hangUp: MockHangUp(),
          clock: ManualClock(),
        ),
        hello: secondHello,
      )
      : WorkerRig()
    var notes: [String?] = []
    var answered = true
    for _ in 0 ..< times {
      let result = await rig.request("server/discover")["result"]
      answered = answered && result["capabilities"] != .null
      notes.append(result["instructions"].string)
    }
    let tools = await rig.request("tools/list")["result"]["tools"]
    rig.hangUpInput()
    await rig.ended()
    return Discovered(
      notes: notes,
      tools: Set(tools.array?.compactMap { $0["name"].string } ?? []),
      answered: answered,
    )
  }
}
