import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

/// A model that holds its host's own id for a background task passes it where
/// cowork wants a dispatch id. The refusal says which id cowork wants, and
/// every task answer names its dispatch under a field that says what it is.
@Suite("tools.sdk-session.every-answer-names-the-id-cowork-wants", .timeLimit(.minutes(1)))
struct EveryAnswerNamesTheIDCoworkWantsTests {
  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-launch-task-names-its-dispatch
  @Test
  func `a launch's task completes naming its dispatch as dispatch-id in both views`() async throws {
    let clock = ManualClock()
    let daemon = MockTaskDaemon()
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let rig = Self.session(daemon, clock: clock)

    let created = await rig.call("dispatch_start", arguments: Self.launch)
    let id = try #require(created["result"]["taskId"].string)
    let finished = await rig.settled(task: id, clock: clock, daemon: daemon)
    await rig.close()

    let answer = finished["result"]
    #expect(answer["structuredContent"]["dispatch-id"] == .string(MockTaskDaemon.dispatch.value))
    #expect(answer["structuredContent"]["id"] == .string(MockTaskDaemon.dispatch.value))
    #expect(try Self.mirrored(answer) == answer["structuredContent"])
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-launch-task-names-its-dispatch

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-task-read-from-its-note-names-its-dispatch
  @Test
  func `a task read from its note completes naming its dispatch as dispatch-id`() async throws {
    let daemon = MockTaskDaemon()
    try await daemon.keep(Self.note())
    await daemon.reckon(.ended(Ending(state: .succeeded, at: Date(timeIntervalSince1970: 3000))))
    let rig = Self.session(daemon)

    let read = await rig.request("tasks/get", params: ["taskId": .string(Self.taskID)])
    await rig.close()

    let answer = read["result"]["result"]
    #expect(read["result"]["status"] == "completed")
    #expect(answer["structuredContent"]["dispatch-id"] == .string(MockTaskDaemon.dispatch.value))
    #expect(try Self.mirrored(answer) == answer["structuredContent"])
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-task-read-from-its-note-names-its-dispatch

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.id-arguments-say-which-id
  @Test
  func `each id argument says it wants a dispatch id or cowork's task id, not the host's own`(
  ) async throws {
    let rig = Self.session(MockTaskDaemon())

    let tools = try #require(await rig.request("tools/list")["result"]["tools"].array)
    await rig.close()

    let described = tools.filter { $0["inputSchema"]["properties"]["id"] != .null }
    #expect(!described.isEmpty)
    for tool in described {
      let words = tool["inputSchema"]["properties"]["id"]["description"].string ?? ""
      #expect(words.contains("d_ and 26 letters and digits"), "\(tool["name"])")
      #expect(words.contains("task id cowork answered a launch with"), "\(tool["name"])")
      #expect(words.contains("own id for its background task"), "\(tool["name"])")
    }
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.id-arguments-say-which-id

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-host-handle-is-told-the-id-wanted
  @Test(arguments: Self.tools, Self.handles)
  func `an id that is neither grammar is refused with the id cowork wants`(
    tool: (String, JSON),
    handle: String,
  ) async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)
    let arguments = try Self.naming(handle, in: tool.1)

    let answer = await rig.call(tool.0, arguments: arguments)
    await rig.close()
    let plain = await Self.plainRefusal(tool.0, arguments: arguments, daemon: daemon)

    let text = try #require(answer["result"]["content"][0]["text"].string)
    let lines = text.split(separator: "\n").map(String.init)
    #expect(answer["result"]["isError"] == true)
    #expect(lines.first == plain)
    #expect(lines.count == 3)
    #expect(text.contains("d_ and 26 letters and digits"))
    #expect(text.contains("dispatch-id field"))
    #expect(text.contains("task id cowork answered a launch with"))
    #expect(text.contains("own id for its background task is neither"))
    #expect(text.contains("dispatch_list with scope session"))
    #expect(!text.contains(handle))
    #expect(await daemon.asks.isEmpty)
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-host-handle-is-told-the-id-wanted

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-refused-task-names-nothing
  @Test
  func `a task that ends as a refusal is answered as before, with no dispatch-id`() async {
    let rig = Self.session(MockTaskDaemon())

    let read = await rig.request("tasks/get", params: ["taskId": .string(Self.taskID)])
    await rig.close()

    let answer = read["result"]["result"]
    #expect(answer["isError"] == true)
    #expect(answer["content"][0]["text"] == "refused: task.unknown")
    #expect(answer["structuredContent"] == .null)
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-refused-task-names-nothing

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-listing-is-unchanged
  @Test
  func `a listing's rows carry no dispatch-id`() async throws {
    let daemon = MockTaskDaemon()
    let rig = Self.session(daemon)

    let listed = await rig.call("dispatch_list", arguments: ["scope": "session"])
    await rig.close()

    let rows = try #require(listed["result"]["structuredContent"]["dispatches"].array)
    #expect(listed["result"]["isError"] != true)
    #expect(rows.allSatisfy { $0["dispatch-id"] == .null })
    #expect(listed["result"]["structuredContent"]["dispatch-id"] == .null)
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#unit-tests.a-listing-is-unchanged
}

private extension EveryAnswerNamesTheIDCoworkWantsTests {
  static let taskID = "c2Vzc2lvbi10YXNrLW9uZQ"
  static let launch: JSON = [
    "backend": "backend", "task": "Watch me", "intent": "Watch me", "workspace": .null,
  ]

  /// A host's own handles for its background tasks, as Claude Code mints
  /// them, and a spelling that is no id at all.
  static let handles = ["khxqnp1n1", "kouqllfgq", "not a dispatch id"]

  /// Every tool that takes an id, with arguments it would otherwise accept.
  static let tools: [(String, JSON)] = [
    ("dispatch_status", [:]),
    ("dispatch_output", ["source": "stdout", "view": "text"]),
    ("dispatch_list", ["scope": "session"]),
    ("dispatch_finish", ["expected_turn_id": 1]),
    ("dispatch_cancel", [:]),
    ("dispatch_reply", ["message": "go on", "expected_turn_id": 1]),
    ("dispatch_resume", ["task": "Carry on", "intent": "Carry on", "workspace": .null]),
  ]

  static func naming(_ handle: String, in arguments: JSON) throws -> JSON {
    var fields = try #require(arguments.object)
    fields["id"] = .string(handle)
    return .object(fields)
  }

  /// The refusal the tool itself gives the id, served without task addressing.
  static func plainRefusal(
    _ tool: String,
    arguments: JSON,
    daemon: MockTaskDaemon,
  ) async -> String? {
    let session = ToolsRig.hello.origin.session
    let handlers = readTools(daemon: daemon, session: session)
      + writeTools(daemon: daemon, session: session, clock: ManualClock())
    guard let handler = handlers.first(where: { $0.name == tool }) else { return nil }
    return await handler.call(arguments: arguments).value["content"][0]["text"].string
  }

  /// The text view parsed back: the same document as the structured content.
  static func mirrored(_ answer: JSON) throws -> JSON {
    let text = try #require(answer["content"].array?.last { $0["type"] == "text" }?["text"].string)
    return try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
  }

  static func note() throws -> TaskNote {
    try TaskNote(
      task: #require(TaskID(taskID)),
      dispatch: MockTaskDaemon.dispatch,
      watch: .launch,
      session: ToolsRig.hello.origin.session,
      createdAt: Date(timeIntervalSince1970: 1000),
    )
  }

  static func session(
    _ daemon: MockTaskDaemon,
    clock: ManualClock = ManualClock(),
  ) -> ServedSessionRig {
    let session = ToolsRig.hello.origin.session
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: session)
        + writeTools(daemon: daemon, session: session, clock: clock),
      declaringTasks: true,
      clock: clock,
    )
  }
}
