import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.discovery.write-registry-composes-sixteen-names")
struct WriteRegistryComposesSixteenNamesTests {
  // @use-case:tools.discovery.write-registry-composes-sixteen-names#unit-tests.input-collections-describe-every-nested-value
  @Test func `input collections describe every nested value`() {
    let daemon = MemoryToolDaemon()
    let tools = readTools(daemon: daemon, session: "s") + writeTools(daemon: daemon, session: "s") +
      childTools(daemon: daemon, environment: ["COWORK_DISPATCH_ID": ToolsRig.id])
    for tool in tools {
      Self.checkShape(tool.schema["inputSchema"], path: tool.name)
    }
  }

  // @use-case:end tools.discovery.write-registry-composes-sixteen-names#unit-tests.input-collections-describe-every-nested-value

  // @use-case:tools.discovery.write-registry-composes-sixteen-names#unit-tests.launch-collection-schemas-match-accepted-values
  @Test(arguments: ["dispatch_start", "dispatch_resume"])
  func `launch collection schemas match accepted values`(name: String) async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(name == "dispatch_start" ? .started(ToolsRig.record.id) :
      .followedUp(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "s").first { $0.name == name })
    let properties = tool.schema["inputSchema"]["properties"]
    #expect(properties["tags"]["items"]["type"] == "string")
    #expect(properties["tool_servers"]["items"] == [
      "oneOf": [
        ["type": "string"],
        [
          "type": "object",
          "properties": [
            "name": ["type": "string"],
            "env": ["type": "object", "additionalProperties": ["type": "string"]],
          ],
          "required": ["name"],
          "additionalProperties": false,
        ],
      ],
    ])
    #expect(properties["teardown"] == [
      "type": "object",
      "properties": [
        "command": ["type": "array", "items": ["type": "string"]],
        "on": ["type": "array", "items": ["type": "string"]],
      ],
      "required": ["command"],
      "additionalProperties": false,
    ])
    let result = await tool.call(arguments: Self.launchArguments(name))
    #expect(result.value["isError"] == false)
    switch try #require(await daemon.recordedAsks.first) {
    case let .startCorrelated(_, launch, _), let .followUp(_, _, launch):
      #expect(launch.tags == ["research"])
      #expect(launch.toolServers.map(\.name) == ["plain", "configured"])
      #expect(launch.toolServers.last?.environment == ["REGION": "日本"])
      #expect(launch.teardown == TeardownPolicy(command: ["/bin/true"], on: ["succeeded"]))
    default: Issue.record("missing launch")
    }
  }

  // @use-case:end tools.discovery.write-registry-composes-sixteen-names#unit-tests.launch-collection-schemas-match-accepted-values

  // @use-case:tools.discovery.write-registry-composes-sixteen-names#unit-tests.malformed-launch-collections-never-mutate
  @Test(arguments: ["dispatch_start", "dispatch_resume"], [
    JSON.object(["tags": [1]]),
    ["tool_servers": [["name": "server", "env": ["KEY": 1]]]],
    ["tool_servers": [["name": "server", "command": ["/bin/true"]]]],
    ["teardown": ["command": [1]]],
    ["teardown": ["command": ["/bin/true"], "extra": true]],
  ])
  func `malformed launch collections never mutate`(name: String, invalid: JSON) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s").first { $0.name == name })
    var arguments = try #require(Self.launchArguments(name).object)
    try arguments.merge(#require(invalid.object)) { _, new in new }
    #expect(await tool.call(arguments: .object(arguments)).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.discovery.write-registry-composes-sixteen-names#unit-tests.malformed-launch-collections-never-mutate

  // @use-case:tools.discovery.write-registry-composes-sixteen-names#unit-tests.inventory
  @Test func inventory() {
    let daemon = MemoryToolDaemon()
    let tools = readTools(daemon: daemon, session: "s") + writeTools(daemon: daemon, session: "s") +
      childTools(
        daemon: daemon,
        environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
      )
    #expect(Set(tools.map(\.name)) == Set([
      "dispatch_start",
      "dispatch_resume",
      "dispatch_reply",
      "dispatch_finish",
      "dispatch_cancel",
      "dispatch_status",
      "dispatch_wait",
      "dispatch_output",
      "dispatch_list",
      "dispatch_tags",
      "backend_list",
      "backend_models",
      "backend_prove",
      "tell_parent",
      "ask_parent",
      "finish",
    ]))
    #expect(Set(Self.resultKeys.keys) == Set(tools.map(\.name)))
    for tool in tools {
      #expect(tool.schema["inputSchema"]["additionalProperties"] == false)
      let description = tool.schema["description"].string ?? ""
      for key in tool.schema["inputSchema"]["properties"].object?.keys.sorted() ?? [] {
        #expect(description.contains("`" + key + "`"), "Missing argument \(tool.name).\(key)")
      }
      #expect(description.contains("Returns"), "Missing result contract \(tool.name)")
      for key in Self.resultKeys[tool.name] ?? [] {
        #expect(description.contains(key), "Missing result key \(tool.name).\(key)")
      }
    }
  }

  // @use-case:end tools.discovery.write-registry-composes-sixteen-names#unit-tests.inventory

  // @use-case:tools.discovery.write-registry-composes-sixteen-names#unit-tests.all-vocabularies-refuse-stray-keys-before-asking
  @Test func `all vocabularies refuse stray keys before asking`() async {
    let daemon = MemoryToolDaemon()
    let tools = writeTools(daemon: daemon, session: "s") + childTools(
      daemon: daemon,
      environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
    )
    for tool in tools {
      let result = await tool.call(arguments: ["unknown": .string(String(
        repeating: "🦉",
        count: 1000,
      ))])
      #expect(result.value["isError"] == true)
      #expect(result.value["structuredContent"] == nil)
      #expect(result.value["content"][0]["text"].string?.utf8.count ?? 0 < 300)
    }
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.discovery.write-registry-composes-sixteen-names#unit-tests.all-vocabularies-refuse-stray-keys-before-asking

  // @use-case:tools.discovery.write-registry-composes-sixteen-names#unit-tests.concurrent-starts-mint-unique-requests-and-dispatches
  @Test(.soak) func `concurrent starts mint unique requests and dispatches`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_start" })
    await withTaskGroup(of: Void.self) { group in
      for index in 0 ..< 100 {
        group.addTask {
          let result = await tool.call(arguments: [
            "backend": "cli",
            "task": .string("Task \(index)"),
            "intent": "Concurrent work",
            "workspace": .null,
          ])
          #expect(result.value["isError"] == false)
        }
      }
    }
    var requests: Set<String> = []
    var dispatches: Set<DispatchID> = []
    for ask in await daemon.recordedAsks {
      guard case let .startCorrelated(request, launch, _) = ask else { Issue.record("wrong ask")
        continue
      }
      requests.insert(request)
      dispatches.insert(launch.id)
    }
    #expect(requests.count == 100)
    #expect(dispatches.count == 100)
  }
  // @use-case:end tools.discovery.write-registry-composes-sixteen-names#unit-tests.concurrent-starts-mint-unique-requests-and-dispatches
}

private extension WriteRegistryComposesSixteenNamesTests {
  static func checkShape(_ schema: JSON, path: String) {
    if schema["type"] == "array" {
      #expect(schema["items"].object != nil, "Missing items: \(path)")
      checkShape(schema["items"], path: path + "[]")
    }
    if schema["type"] == "object" {
      #expect(
        schema["properties"].object != nil || schema["additionalProperties"].object != nil,
        "Missing object shape: \(path)",
      )
      for (key, value) in schema["properties"].object ?? [:] {
        checkShape(value, path: path + "." + key)
      }
      if schema["additionalProperties"].object != nil {
        checkShape(schema["additionalProperties"], path: path + ".*")
      }
    }
    for branch in schema["oneOf"].array ?? [] {
      checkShape(branch, path: path)
    }
  }

  static func launchArguments(_ name: String) -> JSON {
    var fields: [String: JSON] = [
      "task": "Work", "intent": "Check schemas", "workspace": "provisioned",
      "tags": ["research"],
      "tool_servers": ["plain", ["name": "configured", "env": ["REGION": "日本"]]],
      "teardown": ["command": ["/bin/true"], "on": ["succeeded"]],
    ]
    fields[name == "dispatch_start" ? "backend" : "id"] =
      .string(name == "dispatch_start" ? "cli" : ToolsRig.id)
    return .object(fields)
  }

  static let resultKeys: [String: [String]] = [
    "dispatch_start": ["id", "next-for", "next"],
    "dispatch_resume": ["id", "predecessor", "next-for", "next"],
    "dispatch_status": ["id", "state", "next-for", "task"],
    "dispatch_wait": ["id", "reason", "seconds", "waits-run-out", "question", "state"],
    "dispatch_output": ["content", "text", "replaced", "cursor", "offset", "byte-count"],
    "dispatch_list": ["dispatches", "cursor", "refusals"],
    "dispatch_tags": ["tags", "tag-display", "workers", "cursor", "refusals"],
    "dispatch_cancel": ["id", "state"],
    "dispatch_reply": [
      "reply-admission",
      "input-transfer",
      "answer-delivery",
      "in-answer-to-question",
    ],
    "dispatch_finish": ["id", "turn-id", "phase"],
    "tell_parent": ["sent", "maximum"],
    "ask_parent": ["answer", "question-id"],
    "finish": ["recorded", "settled", "outcome"],
    "backend_list": ["backends", "declared_servers", "available", "warnings"],
    "backend_models": ["count", "catalogue"],
    "backend_prove": ["backend", "hands", "hands-basis", "hands-attempts"],
  ]
}
