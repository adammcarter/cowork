import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.launch.tags-preserve-exact-spelling")
struct TagsPreserveExactSpellingTests {
  // @use-case:workers.launch.tags-preserve-exact-spelling#unit-tests.retained
  @Test func retained() async throws {
    let stage = LaunchChoicesStage()
    let tags = ["Group", "é", "e\u{301}"]
    let handle = try await stage.launch(tags: tags)
    _ = try await handle.settled()
    #expect(await stage.records.read(handle.id)?.tags == tags)
  }

  // @use-case:end workers.launch.tags-preserve-exact-spelling#unit-tests.retained

  // @use-case:workers.launch.tags-preserve-exact-spelling#unit-tests.invalid
  @Test(arguments: [[""], [" \n"], ["a\u{0}"], [String(repeating: "é", count: 41)], ["A", "A"]])
  func invalid(tags: [String]) async throws {
    let stage = LaunchChoicesStage()
    await #expect(throws: LaunchRefusal.self) { try await stage.launch(tags: tags) }
    #expect(await stage.spawner.specs.isEmpty)
  }

  // @use-case:end workers.launch.tags-preserve-exact-spelling#unit-tests.invalid

  // @use-case:workers.launch.tags-preserve-exact-spelling#unit-tests.tool-passes-tags-and-provisioning
  @Test func `tool passes tags and provisioning`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_start" })
    let result = await tool.call(arguments: [
      "backend": "c",
      "task": "Work",
      "intent": "Work",
      "workspace": "provisioned",
      "tags": ["Group"],
      "workers": "attached",
      "teardown": ["command": ["/bin/true"]],
    ])
    #expect(result.value["isError"] == false)
    guard case let .startCorrelated(_, request, _) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing start")
      return
    }
    #expect(request.tags == ["Group"])
    #expect(request.provisionWorkspace == true)
    #expect(request.workers == .attached)
    #expect(request.teardown?.command == ["/bin/true"])
  }

  // @use-case:end workers.launch.tags-preserve-exact-spelling#unit-tests.tool-passes-tags-and-provisioning

  // @use-case:workers.launch.tags-preserve-exact-spelling#unit-tests.concurrent-labels
  @Test(.soak) func `concurrent labels`() async throws {
    let stage = LaunchChoicesStage()
    try await withThrowingTaskGroup(of: Void.self) { group in
      for seed in 1 ... 50 {
        group.addTask {
          let id = RecordStage.mint(seed: UInt64(seed))
          let label = "Group \(seed)"
          let handle = try await stage.launcher.launch(LaunchRequest(
            id: id,
            intent: "Work",
            origin: Origin(session: "s"),
            invocation: InvocationRequest(task: "Work"),
            tags: [label],
          ), as: "c")
          _ = try await handle.settled()
          #expect(await stage.records.read(id)?.tags == [label])
        }
      }
      try await group.waitForAll()
    }
  }

  // @use-case:end workers.launch.tags-preserve-exact-spelling#unit-tests.concurrent-labels

  // @use-case:workers.launch.tags-preserve-exact-spelling#unit-tests.socket-stamp-preserves-choices
  @Test func `socket stamp preserves choices`() async throws {
    let rig = try await WriteToolsRig.open()
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_start" })
    let result = await tool.call(arguments: [
      "backend": "c",
      "task": "Work",
      "intent": "Work",
      "workspace": .null,
      "tags": ["Through Socket"],
      "workers": "attached",
    ])
    #expect(result.value["isError"] == false)
    let id = try #require(result.value["structuredContent"]["id"].string.flatMap(DispatchID.init))
    #expect(try await rig.stage.records.read(id)?.tags == ["Through Socket"])
    await rig.close()
  }
  // @use-case:end workers.launch.tags-preserve-exact-spelling#unit-tests.socket-stamp-preserves-choices
}
