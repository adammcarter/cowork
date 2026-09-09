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
    for tool in tools {
      #expect(tool.schema["inputSchema"]["additionalProperties"] == false)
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

//: @use-case:end tools.discovery.write_registry_composes_sixteen_names
