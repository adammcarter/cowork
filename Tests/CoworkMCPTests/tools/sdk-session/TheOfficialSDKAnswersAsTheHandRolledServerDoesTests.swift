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
  func `tools list shows the read tools, closed, annotated and taking a task id`() async throws {
    let rig = ToolsRig()

    let tools = try #require(await rig.request("tools/list")["result"]["tools"].array)

    #expect(tools.map { $0["name"] } == Self.readTools)
    for tool in tools {
      #expect(tool["inputSchema"]["additionalProperties"] == false)
      #expect(tool["annotations"]["readOnlyHint"] == true)
      #expect(tool["annotations"]["title"].string?.isEmpty == false)
      #expect(tool["outputSchema"]["type"] == "object")
      let id = tool["inputSchema"]["properties"]["id"]["description"]
      #expect(id == .null || id.string?.hasSuffix(Self.taskIDNote) == true)
    }
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-catalogue

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-answers
  @Test(arguments: Self.readOnlyCalls)
  func `a read-only tool answers with the same facts in text and structure`(
    tool: String,
    arguments: JSON,
  ) async throws {
    let rig = ToolsRig()

    let answer = await Self.answer(rig.call(tool, arguments: arguments))

    #expect(answer["isError"] == false)
    let facts = try #require(answer["structuredContent"].object)
    let text = try #require(answer["content"].array?.last?["text"].string)
    if tool == "dispatch_status" {
      // One dispatch's report: its text is its structured content as JSON.
      #expect(try JSONDecoder().decode(JSON.self, from: Data(text.utf8)) == .object(facts))
    } else {
      for key in facts.keys {
        #expect(text.contains(key + ":"))
      }
    }
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-answers

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-progress
  @Test
  func `a call with a progress token reports its start and its end`() async {
    let rig = ToolsRig()

    _ = await rig.call(
      "dispatch_tags",
      arguments: ["scope": "session"],
      meta: ["progressToken": "tick"],
    )

    #expect(Self.progress(of: rig) == [
      ["progressToken": "tick", "progress": 0, "total": 1],
      ["progressToken": "tick", "progress": 1, "total": 1],
    ])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-progress

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-refusals
  @Test(arguments: Self.refusedCalls)
  func `a malformed call is refused as it always was`(
    call: JSON,
    refusal: JSON,
  ) async {
    let rig = ToolsRig()

    let reply = await rig.request("tools/call", params: call)

    #expect(Self.refusal(of: reply) == refusal)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.same-refusals

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.unnameable-id
  @Test(arguments: Self.unnameableIDs)
  func `an id the session cannot name is refused and nothing runs`(id: JSON) async {
    let rig = ToolsRig()

    await rig.send(Self.call(id: id))

    #expect(await rig.channel.until { _ in Self.refusal(in: rig) == -32600 })
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.unnameable-id

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.duplicate-pending-id
  @Test
  func `a second request under a pending id is refused and the first keeps running`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()

    await rig.send(Self.call(id: "same"))
    #expect(await rig.daemon.until { $0.statusCount == 1 })
    await rig.send(Self.call(id: "same"))

    #expect(await rig.response(id: "same")["error"]["code"] == -32600)
    #expect(await rig.daemon.statusCount == 1)
    await rig.close()
    #expect(await rig.daemon.closes == 1)
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.duplicate-pending-id

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.cancelled-id-reusable
  @Test
  func `a cancelled request frees its id for the next request`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()

    await rig.send(Self.call(id: "held"))
    #expect(await rig.daemon.until { $0.statusCount == 1 })
    await rig.send([
      "jsonrpc": "2.0",
      "method": "notifications/cancelled",
      "params": ["requestId": "held"],
    ])
    #expect(await rig.daemon.until { $0.cancelled == 1 })
    await rig.send(Self.call(id: "held"))

    #expect(await rig.daemon.until { $0.statusCount == 2 })
    #expect(Self.refusal(in: rig) == nil)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.cancelled-id-reusable
  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.pending-ceiling
  @Test
  func `no more than 1024 requests are held open at once`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()

    for number in 0 ..< 1024 {
      await rig.send(Self.call(id: .integer(Int64(number))))
    }
    #expect(await rig.daemon.until { $0.statusCount == 1024 })
    await rig.send(Self.call(id: "one-too-many"))

    #expect(await rig.response(id: "one-too-many")["error"]["code"] == -32600)
    #expect(await rig.daemon.statusCount == 1024)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.pending-ceiling

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.refused-frames
  @Test(arguments: ["too long", "too deep"])
  func `a frame too long or too deep is answered and the session goes on`(frame: String) async {
    let rig = ToolsRig()

    rig.channel.arrive(Self.refusedFrame(frame) + [10])

    #expect(await rig.channel.until { _ in Self.refusal(in: rig) == -32700 })
    #expect(await rig.request("tools/list")["result"]["tools"].array?.count == 3)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.refused-frames

  // @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.handshake-refused
  @Test(arguments: ["2025-06-18", "2025-11-25"])
  func `a client that offers only a handshake revision is refused`(version: String) async {
    let rig = ToolsRig()

    let answer = await rig.request("initialize", params: [
      "protocolVersion": .string(version),
      "capabilities": [:],
      "clientInfo": ["name": "test", "version": "1"],
    ])

    #expect(answer["result"] == JSON.null)
    #expect(answer["error"]["code"].integer != nil)
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#unit-tests.handshake-refused
}

private extension TheOfficialSDKAnswersAsTheHandRolledServerDoesTests {
  /// The sentence the SDK session adds to each `id` argument, and nothing
  /// else it changes in a tool list (every-parent-tool-accepts-a-task-id).
  static let taskIDNote = "That is d_ and 26 letters and digits, the dispatch-id of a cowork "
    + "answer. The task id cowork answered a launch with is accepted too, and stands for the "
    + "dispatch its task watches; a host's own id for its background task is neither."

  /// The read tools a parent session serves, in the order it lists them.
  static let readTools: [JSON] = [
    "dispatch_status",
    "dispatch_list",
    "dispatch_tags",
  ]

  static let readOnlyCalls: [(String, JSON)] = [
    ("dispatch_list", ["scope": "session"]),
    ("dispatch_list", ["scope": "global", "max_rows": 5]),
    ("dispatch_tags", ["scope": "session"]),
    ("dispatch_status", ["id": .string(ToolsRig.id)]),
    ("dispatch_status", ["id": .string(ToolsRig.id), "detail": "with_full_task"]),
  ]

  /// Each malformed call and its refusal, pinned as the SDK session gave it
  /// while the hand-rolled server still ran beside it and answered the same.
  static let refusedCalls: [(call: JSON, refusal: JSON)] = [
    (["name": "no_such_tool", "arguments": [:]], [
      "code": -32602,
      "message": "Invalid params: Unknown tool: no_such_tool",
    ]),
    (["name": "dispatch_list", "arguments": "not an object"], [
      "code": -32602,
      "message": "Invalid params: Invalid params for tools/call: wrong type at params.arguments",
    ]),
    (["name": "dispatch_list", "arguments": ["scope": "session", "undeclared": true]], [
      "content": [
        [
          "text": "refused: argument.undeclared: Undeclared argument: undeclared",
          "type": "text",
        ],
      ],
      "isError": true,
      "structuredContent": .null,
    ]),
    (["name": "dispatch_list", "arguments": [:]], [
      "content": [
        [
          "text": "refused: argument.missing: Missing required argument: scope",
          "type": "text",
        ],
      ],
      "isError": true,
      "structuredContent": .null,
    ]),
    (["name": "dispatch_status", "arguments": ["id": .string(ToolsRig.id), "timeout_ms": 0]], [
      "content": [
        [
          "text": "refused: argument.undeclared: Undeclared argument: timeout_ms",
          "type": "text",
        ],
      ],
      "isError": true,
      "structuredContent": .null,
    ]),
    (["name": "dispatch_status", "arguments": [:]], [
      "content": [
        [
          "text": "refused: argument.missing: Missing required argument: id",
          "type": "text",
        ],
      ],
      "isError": true,
      "structuredContent": .null,
    ]),
    // Not "not-a-dispatch-id": the SDK session reads that spelling as a task
    // id and asks the daemon for its note (every-parent-tool-accepts-a-task-id).
    (["name": "dispatch_status", "arguments": ["id": "not a dispatch id"]], [
      "content": [
        [
          "text": .string([
            "refused: dispatch.invalid_id: id must be a dispatch identifier",
            "id takes a dispatch id, d_ and 26 letters and digits, as in the dispatch-id field "
              + "of a cowork answer, or the task id cowork answered a launch with.",
            "A host's own id for its background task is neither, and cowork never sees it; "
              + "dispatch_list with scope session lists this session's dispatch ids.",
          ].joined(separator: "\n")),
          "type": "text",
        ],
      ],
      "isError": true,
      "structuredContent": .null,
    ]),
  ]

  static let unnameableIDs: [JSON] = [
    .string(String(repeating: "x", count: 257)),
    .number(1.5),
    .bool(true),
  ]

  /// One past each bound the session holds: a line longer than
  /// `LineFrames.ceiling`, and arrays nested 65 deep.
  static func refusedFrame(_ name: String) -> [UInt8] {
    guard name == "too deep" else {
      return Array(repeating: UInt8(ascii: " "), count: LineFrames.ceiling + 1)
    }
    return Array((String(repeating: "[", count: 65) + String(repeating: "]", count: 65)).utf8)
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
        "name": "dispatch_status",
        "arguments": ["id": .string(ToolsRig.id)],
        "_meta": .object(ToolsRig.statelessMeta),
      ],
    ]
  }

  /// What a caller reads from a refusal: a protocol error's code and
  /// message, or a tool's error result.
  static func refusal(of reply: JSON) -> JSON {
    if reply["error"] != .null {
      return ["code": reply["error"]["code"], "message": reply["error"]["message"]]
    }
    return answer(reply)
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
