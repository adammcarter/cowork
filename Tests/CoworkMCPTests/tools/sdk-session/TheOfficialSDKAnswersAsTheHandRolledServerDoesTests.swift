import CoworkToolKit
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does",
  .timeLimit(.minutes(1)),
)
struct TheOfficialSDKAnswersAsTheHandRolledServerDoesTests {
  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-catalogue
  @Test
  func `tools list shows the same tools, schemas and annotations`() async throws {
    let (old, new) = await Self.servers()

    let before = await old.request("tools/list")["result"]["tools"]
    let after = await new.request("tools/list")["result"]["tools"]

    #expect(try #require(before.array).count == 4)
    #expect(after != before, "the SDK's id arguments say a task id is accepted")
    #expect(Self.withoutTaskIDNotes(after) == before)
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-catalogue

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-answers
  @Test(arguments: Self.readOnlyCalls)
  func `a read-only tool gives the same answer through either server`(
    tool: String,
    arguments: JSON,
  ) async {
    let (old, new) = await Self.servers()

    let before = await old.call(tool, arguments: arguments)
    let after = await new.call(tool, arguments: arguments)

    #expect(Self.answer(before)["isError"] == false)
    #expect(Self.answer(after) == Self.answer(before))
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-answers

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-progress
  @Test
  func `a call with a progress token reports the same progress`() async {
    let (old, new) = await Self.servers()

    _ = await old.call(
      "dispatch_tags",
      arguments: ["scope": "session"],
      meta: ["progressToken": "tick"],
    )
    _ = await new.call(
      "dispatch_tags",
      arguments: ["scope": "session"],
      meta: ["progressToken": "tick"],
    )

    #expect(Self.progress(of: new) == Self.progress(of: old))
    #expect(Self.progress(of: old).count == 2)
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-progress

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-refusals
  @Test(arguments: Self.refusedCalls)
  func `a call the hand-rolled server refuses is refused the same way`(
    tool: String,
    arguments: JSON,
  ) async {
    let (old, new) = await Self.servers()

    let before = await old.request(
      "tools/call",
      params: ["name": .string(tool), "arguments": arguments],
    )
    let after = await new.request(
      "tools/call",
      params: ["name": .string(tool), "arguments": arguments],
    )

    #expect(after["error"]["code"] == before["error"]["code"])
    #expect(Self.answer(after) == Self.answer(before))
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-refusals

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.unnameable-id
  @Test(arguments: Self.unnameableIDs)
  func `an id the session cannot name is refused and nothing runs`(id: JSON) async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.send(Self.call(id: id))
    }

    for rig in [old, new] {
      #expect(await eventually { Self.refusal(in: rig) == -32600 })
      #expect(await rig.daemon.askNames.isEmpty)
    }
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.unnameable-id

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.duplicate-pending-id
  @Test
  func `a second request under a pending id is refused and the first keeps running`() async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.holdWaits()
      await rig.send(Self.call(id: "same"))
      #expect(await eventually { await rig.daemon.waitCount == 1 })
      await rig.send(Self.call(id: "same"))
    }

    for rig in [old, new] {
      #expect(await rig.response(id: "same")["error"]["code"] == -32600)
      #expect(await rig.daemon.waitCount == 1)
      await rig.close()
      #expect(await rig.daemon.closes == 1)
    }
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.duplicate-pending-id

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.cancelled-id-reusable
  @Test
  func `a cancelled request frees its id for the next request`() async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.holdWaits()
      await rig.send(Self.call(id: "held"))
      #expect(await eventually { await rig.daemon.waitCount == 1 })
      await rig.send([
        "jsonrpc": "2.0",
        "method": "notifications/cancelled",
        "params": ["requestId": "held"],
      ])
      #expect(await eventually { await rig.daemon.cancelled == 1 })
      await rig.send(Self.call(id: "held"))
    }

    for rig in [old, new] {
      #expect(await eventually { await rig.daemon.waitCount == 2 })
      #expect(Self.refusal(in: rig) == nil)
    }
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.cancelled-id-reusable
  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.pending-ceiling
  @Test
  func `no more than 1024 requests are held open at once`() async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.holdWaits()
      for number in 0 ..< 1024 {
        await rig.send(Self.call(id: .integer(Int64(number))))
      }
      #expect(await eventually { await rig.daemon.waitCount == 1024 })
      await rig.send(Self.call(id: "one-too-many"))
    }

    for rig in [old, new] {
      #expect(await rig.response(id: "one-too-many")["error"]["code"] == -32600)
      #expect(await rig.daemon.waitCount == 1024)
    }
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.pending-ceiling

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.refused-frames
  @Test(arguments: ["too long", "too deep"])
  func `a frame too long or too deep is answered and the session goes on`(frame: String) async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      rig.channel.arrive(Self.refusedFrame(frame) + [10])
    }

    for rig in [old, new] {
      #expect(await eventually { Self.refusal(in: rig) == -32700 })
      #expect(await rig.request("tools/list")["result"]["tools"].array?.count == 4)
    }
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.refused-frames

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.handshake-refused
  @Test(arguments: ["2025-06-18", "2025-11-25"])
  func `a client that offers only a handshake revision is refused`(version: String) async {
    let new = ToolsRig(throughSDK: true)

    let answer = await new.initialize(version: version)

    #expect(answer["result"] == .null)
    #expect(answer["error"]["code"].integer != nil)
    #expect(await new.daemon.askNames.isEmpty)
    await new.close()
  }
  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.handshake-refused
}

private extension TheOfficialSDKAnswersAsTheHandRolledServerDoesTests {
  /// The sentence the SDK session adds to each `id` argument, and nothing
  /// else it changes in a tool list (every-parent-tool-accepts-a-task-id).
  static let taskIDNote = "A task id is accepted too, and stands for the dispatch its task watches."

  /// The tool list with that sentence taken back out of each `id` argument.
  static func withoutTaskIDNotes(_ tools: JSON) -> JSON {
    guard let list = tools.array else { return tools }
    return .array(list.map { tool in
      guard var fields = tool.object, var input = fields["inputSchema"]?.object,
            var properties = input["properties"]?.object, var id = properties["id"]?.object,
            let said = id["description"]?.string else { return tool }
      if said == "A dispatch id. " + taskIDNote {
        id["description"] = nil
      } else if said.hasSuffix(" " + taskIDNote) {
        id["description"] = .string(String(said.dropLast(taskIDNote.count + 1)))
      }
      properties["id"] = .object(id)
      input["properties"] = .object(properties)
      fields["inputSchema"] = .object(input)
      return .object(fields)
    })
  }

  static let readOnlyCalls: [(String, JSON)] = [
    ("dispatch_list", ["scope": "session"]),
    ("dispatch_list", ["scope": "global", "max_rows": 5]),
    ("dispatch_tags", ["scope": "session"]),
    ("dispatch_status", ["id": .string(ToolsRig.id)]),
    ("dispatch_status", ["id": .string(ToolsRig.id), "detail": "with_full_task"]),
    ("dispatch_wait", ["id": .string(ToolsRig.id), "timeout_seconds": 1]),
  ]

  static let refusedCalls: [(String, JSON)] = [
    ("no_such_tool", [:]),
    ("dispatch_list", "not an object"),
    ("dispatch_list", ["scope": "session", "undeclared": true]),
    ("dispatch_list", [:]),
    ("dispatch_wait", ["id": .string(ToolsRig.id), "timeout_ms": 0]),
    ("dispatch_status", [:]),
    // Not "not-a-dispatch-id": the SDK session reads that spelling as a task
    // id and asks the daemon for its note (every-parent-tool-accepts-a-task-id).
    ("dispatch_status", ["id": "not a dispatch id"]),
  ]

  static let unnameableIDs: [JSON] = [
    .string(String(repeating: "x", count: 257)),
    .number(1.5),
    .bool(true),
  ]

  /// One past each bound the hand-rolled server holds: a line longer than
  /// `LineFrames.ceiling`, and arrays nested 65 deep.
  static func refusedFrame(_ name: String) -> [UInt8] {
    guard name == "too deep" else {
      return Array(repeating: UInt8(ascii: " "), count: LineFrames.ceiling + 1)
    }
    return Array((String(repeating: "[", count: 65) + String(repeating: "]", count: 65)).utf8)
  }

  /// Both servers, each ready for its first call: the hand-rolled one has
  /// been initialized, the SDK one needs nothing before a request.
  static func servers() async -> (ToolsRig, ToolsRig) {
    let old = ToolsRig()
    _ = await old.initialize()
    return (old, ToolsRig(throughSDK: true))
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

  static func call(id: JSON) -> JSON {
    [
      "jsonrpc": "2.0",
      "id": id,
      "method": "tools/call",
      "params": [
        "name": "dispatch_wait",
        "arguments": ["id": .string(ToolsRig.id)],
        "_meta": .object(ToolsRig.statelessMeta),
      ],
    ]
  }

  static func refusal(in rig: ToolsRig) -> Int64? {
    rig.messages.lazy.compactMap { $0["error"]["code"].integer }.first
  }

  static func progress(of rig: ToolsRig) -> [JSON] {
    rig.messages
      .filter { $0["method"] == "notifications/progress" }
      .map { $0["params"] }
  }
}
