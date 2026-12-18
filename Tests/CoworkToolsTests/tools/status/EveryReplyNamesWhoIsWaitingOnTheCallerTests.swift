import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

/// An agent that never started a monitor learns a child has spoken only by
/// calling status on the right dispatch at the right moment, and nothing
/// prompts it to. So every reply answers the question nobody asked.
@Suite("tools.status.every-reply-names-who-is-waiting-on-the-caller", .timeLimit(.minutes(1)))
struct EveryReplyNamesWhoIsWaitingOnTheCallerTests {
  // @use-case:tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.a-reply-about-nothing-to-do-with-dispatches-still-names-who-is-waiting
  @Test func `a reply about nothing to do with dispatches still names who is waiting`(
  ) async throws {
    let stage = Stage()
    await stage.daemon.stage(Self.running(1), view: .asking("Which option?"))
    await stage.daemon.stage(Self.running(2), view: .speaking(["progress"], unread: 1))
    let reply = await stage.call("backend_list")

    let first = try #require(reply["result"]["content"].array?.first?["text"].string)
    #expect(first.contains("waiting-on-you: 1 question"))
    #expect(first.contains(Self.running(1).id.value))
    #expect(first.contains("unread: 1 message"))
    #expect(first.contains(Self.running(2).id.value))
    // Two clauses, never one count: a question has stopped a worker dead and an
    // unread message has not.
    #expect(first.contains(";"))

    let fact = reply["result"]["structuredContent"]["waiting-on-you"]
    #expect(fact["questions"] == .integer(1))
    #expect(fact["question-ids"] == .array([.string(Self.running(1).id.value)]))
    #expect(fact["unread-messages"] == .integer(1))
    #expect(fact["unread-ids"] == .array([.string(Self.running(2).id.value)]))

    // The caller's own answer is still there, underneath.
    #expect(reply["result"]["isError"] != true)
    #expect(reply["result"]["content"].array?.count == 2)
    #expect(reply["result"]["structuredContent"]["backends"] != .null)
    await stage.close()
  }

  // @use-case:end tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.a-reply-about-nothing-to-do-with-dispatches-still-names-who-is-waiting

  // @use-case:tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.each-clause-stands-alone-when-only-one-of-the-two-is-outstanding
  @Test func `each clause stands alone when only one of the two is outstanding`() async throws {
    let asking = Stage()
    await asking.daemon.stage(Self.running(1), view: .asking("Which option?"))
    let asked = await asking.call("backend_list")
    let question = try #require(asked["result"]["content"].array?.first?["text"].string)
    #expect(question.hasPrefix("waiting-on-you: 1 question"))
    #expect(!question.contains("unread"))
    await asking.close()

    let speaking = Stage()
    await speaking.daemon.stage(Self.running(2), view: .speaking(["a", "b"], unread: 2))
    let spoke = await speaking.call("backend_list")
    let unread = try #require(spoke["result"]["content"].array?.first?["text"].string)
    #expect(unread.hasPrefix("unread: 2 messages"))
    #expect(!unread.contains("waiting-on-you"))
    await speaking.close()
  }

  // @use-case:end tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.each-clause-stands-alone-when-only-one-of-the-two-is-outstanding

  // @use-case:tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.it-is-silent-when-there-is-nothing-outstanding
  @Test func `it is silent when there is nothing outstanding`() async {
    let quiet = Stage()
    await quiet.daemon.stage(Self.running(1), view: .speaking(["a"], unread: 0))
    let reply = await quiet.call("backend_list")
    #expect(reply["result"]["content"].array?.count == 1)
    #expect(Self.text(reply).allSatisfy { !$0.contains("waiting-on-you") })
    #expect(reply["result"]["structuredContent"]["waiting-on-you"] == .null)
    await quiet.close()
  }

  // @use-case:end tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.it-is-silent-when-there-is-nothing-outstanding

  // @use-case:tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.an-ended-dispatch-is-nothing-outstanding-whatever-its-journal-holds
  @Test func `an ended dispatch is nothing outstanding, whatever its journal holds`(
  ) async {
    let stage = Stage()
    var record = Self.running(1)
    record.ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1), exitStatus: 0)
    record.completion = Completion(at: Date(timeIntervalSince1970: 1), processObserved: true)
    await stage.daemon.stage(record, view: .asking("Which option?", unread: 3))
    let reply = await stage.call("backend_list")
    #expect(reply["result"]["content"].array?.count == 1)
    #expect(Self.text(reply).allSatisfy { !$0.contains("waiting-on-you") })
    await stage.close()
  }

  // @use-case:end tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.an-ended-dispatch-is-nothing-outstanding-whatever-its-journal-holds

  // @use-case:tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.a-session-listing-that-faults-costs-the-line-and-not-the-answer
  @Test func `a session listing that faults costs the line and not the answer`() async {
    let stage = Stage()
    await stage.daemon.stage(Self.running(1), view: .asking("Which option?"))
    await stage.daemon.failListings()
    let reply = await stage.call("backend_list")
    #expect(reply["result"]["isError"] != true)
    #expect(reply["result"]["content"].array?.count == 1)
    #expect(reply["result"]["structuredContent"]["backends"] != .null)
    await stage.close()
  }

  // @use-case:end tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.a-session-listing-that-faults-costs-the-line-and-not-the-answer

  // @use-case:tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.a-session-that-does-not-name-waiting-workers-asks-for-no-listing
  @Test func `a session that does not name waiting workers asks for no listing`() async {
    let stage = Stage(naming: false)
    await stage.daemon.stage(Self.running(1), view: .asking("Which option?"))
    let reply = await stage.call("backend_list")
    #expect(reply["result"]["content"].array?.count == 1)
    #expect(await stage.daemon.listings == 0)
    await stage.close()
  }
  // @use-case:end tools.status.every-reply-names-who-is-waiting-on-the-caller#unit-tests.a-session-that-does-not-name-waiting-workers-asks-for-no-listing
}

private extension EveryReplyNamesWhoIsWaitingOnTheCallerTests {
  /// One served session over an in-memory channel, with a daemon that answers
  /// the listing and each conversation view separately.
  struct Stage {
    let channel = MemoryChannel()
    let daemon = MockWaitingWorkersDaemon()
    private let cache = ToolMessageCache()
    private let running: Task<Void, Never>

    init(naming: Bool = true) {
      let daemon = daemon
      let server = sdkToolServer(
        input: channel,
        output: channel,
        daemon: daemon,
        hello: ToolsRig.hello,
        handlers: writeTools(daemon: daemon, session: ToolsRig.hello.origin.session),
        namingWaitingWorkers: naming,
        diagnostics: MemoryDiagnosticLines(),
      )
      running = Task { await server.run() }
    }

    func call(_ tool: String) async -> JSON {
      let id = JSON.string(UUID().uuidString)
      let request: JSON = [
        "jsonrpc": "2.0", "id": id, "method": "tools/call",
        "params": [
          "name": .string(tool),
          "arguments": [:],
          "_meta": .object(ToolsRig.statelessMeta),
        ],
      ]
      if let bytes = try? request.bytes() {
        channel.arrive(bytes + [10])
      }
      await channel.until { cache.read($0.pushed).contains { $0["id"] == id } }
      return cache.read(channel.pushed).first { $0["id"] == id } ?? .null
    }

    func close() async {
      channel.hangUp()
      await running.value
    }
  }

  static func running(_ seed: UInt64) -> Record {
    var generator = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &generator, at: seed),
      backend: "backend",
      intent: "Prove the banner",
      origin: ToolsRig.hello.origin,
      startedAt: Date(timeIntervalSince1970: 0),
    )
  }

  static func text(_ reply: JSON) -> [String] {
    reply["result"]["content"].array?.compactMap { $0["text"].string } ?? []
  }
}
