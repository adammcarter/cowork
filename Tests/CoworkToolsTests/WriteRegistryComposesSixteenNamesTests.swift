import CoworkDaemon

//: @use-case:tools.discovery.write_registry_composes_sixteen_names
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.discovery.write_registry_composes_sixteen_names")
struct WriteRegistryComposesSixteenNamesTests {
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
}

private extension WriteRegistryComposesSixteenNamesTests {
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

//: @use-case:end tools.discovery.write_registry_composes_sixteen_names
