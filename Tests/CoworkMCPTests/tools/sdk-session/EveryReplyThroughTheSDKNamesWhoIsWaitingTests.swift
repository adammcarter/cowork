import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting",
  .timeLimit(.minutes(1)),
)
struct EveryReplyThroughTheSDKNamesWhoIsWaitingTests {
  // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.same-line-and-fact
  @Test
  func `both servers open the reply with the same line and the same fact`() async throws {
    let (old, new) = await Self.sessions { daemon in
      await daemon.stage(Self.running(1), view: .asking("Which option?"))
      await daemon.stage(Self.running(2), view: .speaking(["progress"], unread: 1))
    }

    let before = await old.rig.call("backend_list")
    let after = await new.rig.call("backend_list")

    let line = try #require(Self.answer(after)["content"].array?.first?["text"].string)
    #expect(line == "waiting-on-you: 1 question (\(Self.running(1).id.value)); "
      + "unread: 1 message (\(Self.running(2).id.value))")
    #expect(Self.answer(after)["structuredContent"]["waiting-on-you"]["questions"] == .integer(1))
    #expect(Self.answer(after)["structuredContent"]["backends"] != .null)
    #expect(Self.answer(after) == Self.answer(before))
    await old.rig.close()
    await new.rig.close()
  }

  // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.same-line-and-fact

  // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.gone-once-answered
  @Test
  func `once the question is answered the next reply has no line on either server`() async {
    let (old, new) = await Self.sessions { daemon in
      await daemon.stage(Self.running(1), view: .asking("Which option?"))
    }

    for session in [old, new] {
      let reply = await session.rig.call("backend_list")
      #expect(Self.lines(reply).count == 2)
      await session.daemon.settle(Self.running(1).id, view: .speaking([], unread: 0))
    }
    let before = await old.rig.call("backend_list")
    let after = await new.rig.call("backend_list")

    #expect(Self.lines(after).count == 1)
    #expect(Self.lines(after).allSatisfy { !$0.contains("waiting-on-you") })
    #expect(Self.answer(after)["structuredContent"]["waiting-on-you"] == .null)
    #expect(Self.answer(after) == Self.answer(before))
    await old.rig.close()
    await new.rig.close()
  }

  // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.gone-once-answered

  // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.faulted-listing
  @Test
  func `a faulted listing costs the line and not the answer on either server`() async {
    let (old, new) = await Self.sessions { daemon in
      await daemon.stage(Self.running(1), view: .asking("Which option?"))
      await daemon.failListings()
    }

    let before = await old.rig.call("backend_list")
    let after = await new.rig.call("backend_list")

    #expect(Self.answer(after)["isError"] == false)
    #expect(Self.lines(after).count == 1)
    #expect(Self.answer(after) == Self.answer(before))
    await old.rig.close()
    await new.rig.close()
  }

  // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.faulted-listing

  // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.tool-errors
  @Test(arguments: Self.erringCalls)
  func `a tool's own error carries the line, the same on both`(
    tool: String,
    arguments: JSON,
  ) async {
    let (old, new) = await Self.sessions { daemon in
      await daemon.stage(Self.running(1), view: .asking("Which option?"))
    }

    let before = await old.rig.call(tool, arguments: arguments)
    let after = await new.rig.call(tool, arguments: arguments)

    #expect(Self.answer(after)["isError"] == true)
    #expect(Self.lines(after).first?.hasPrefix("waiting-on-you: 1 question") == true)
    #expect(Self.answer(after) == Self.answer(before))
    await old.rig.close()
    await new.rig.close()
  }

  // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.tool-errors

  // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.refusals
  @Test
  func `a refused call carries no line on either server`() async {
    let (old, new) = await Self.sessions { daemon in
      await daemon.stage(Self.running(1), view: .asking("Which option?"))
    }

    let before = await old.rig.call("no_such_tool")
    let after = await new.rig.call("no_such_tool")

    #expect(before["error"]["code"] == -32602)
    #expect(after["error"]["code"] == before["error"]["code"])
    #expect(after["result"] == .null)
    await old.rig.close()
    await new.rig.close()
  }

  // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.refusals

  // @use-case:tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.unnamed-session
  @Test
  func `a session that names nobody asks the daemon for no listing`() async {
    let daemon = MockWaitingWorkersDaemon()
    await daemon.stage(Self.running(1), view: .asking("Which option?"))
    let rig = ServedSessionRig(
      throughSDK: true,
      daemon: daemon,
      handlers: Self.parentTools(daemon),
    )

    let reply = await rig.call("backend_list")

    #expect(Self.lines(reply).count == 1)
    #expect(await daemon.listings == 0)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.every-reply-through-the-sdk-names-who-is-waiting#unit-tests.unnamed-session
}

private extension EveryReplyThroughTheSDKNamesWhoIsWaitingTests {
  struct Session {
    let rig: ServedSessionRig
    let daemon: MockWaitingWorkersDaemon
  }

  static let erringCalls: [(String, JSON)] = [
    // Not "not-a-dispatch-id": the SDK session reads that spelling as a task
    // id and asks the daemon for its note (every-parent-tool-accepts-a-task-id).
    ("dispatch_status", ["id": "not a dispatch id"]),
    ("dispatch_list", ["scope": "session", "undeclared": true]),
  ]

  /// A parent session on each server, naming who is waiting, each over its
  /// own daemon staged the same way.
  static func sessions(
    staging: (MockWaitingWorkersDaemon) async -> Void,
  ) async -> (Session, Session) {
    var made: [Session] = []
    for throughSDK in [false, true] {
      let daemon = MockWaitingWorkersDaemon()
      await staging(daemon)
      let rig = ServedSessionRig(
        throughSDK: throughSDK,
        daemon: daemon,
        handlers: parentTools(daemon),
        namingWaitingWorkers: true,
      )
      made.append(Session(rig: rig, daemon: daemon))
    }
    return (made[0], made[1])
  }

  /// A parent's read and write tools, as a parent session serves them.
  static func parentTools(_ daemon: MockWaitingWorkersDaemon) -> [any ToolHandling] {
    let session = ToolsRig.hello.origin.session
    return readTools(daemon: daemon, session: session) + writeTools(
      daemon: daemon,
      session: session,
    )
  }

  static func running(_ seed: UInt64) -> Record {
    var generator = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &generator, at: seed),
      backend: "backend",
      intent: "Prove the line",
      origin: ToolsRig.hello.origin,
      startedAt: Date(timeIntervalSince1970: 0),
    )
  }

  /// What a caller reads from a tool's answer, and nothing the SDK adds
  /// around it.
  static func answer(_ response: JSON) -> JSON {
    let result = response["result"]
    return [
      "content": result["content"],
      "structuredContent": result["structuredContent"],
      "isError": result["isError"].boolean.map(JSON.bool) ?? false,
    ]
  }

  static func lines(_ response: JSON) -> [String] {
    response["result"]["content"].array?.compactMap { $0["text"].string } ?? []
  }
}
