import CoworkContract
import CoworkRecords
import CoworkTools
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.workspace.teardown-output-is-retained")
struct TeardownOutputIsRetainedTests {
  // @use-case:workers.workspace.teardown-output-is-retained#unit-tests.bounded-redacted-streams
  @Test func `bounded redacted streams`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = FileRecordStore(root: root)
    var record = ToolsRig.record
    record.launchFacts = LaunchFacts(
      backendFingerprint: "test",
      workers: "attached",
      provisionedWorkspace: WorkspaceLease(path: "/work", device: 1, inode: 1),
      teardown: TeardownPolicy(command: ["/bin/false"]),
    )
    try await records.create(record)
    let secret = "credential-secret-value"
    let spawner = MockSpawner(fallback: .init(
      stdout: Data((secret + String(repeating: "a", count: 70000)).utf8),
      stderr: Data(secret.utf8),
      ending: .exited(7),
    ))
    let cleanup = workspaceCleanup(
      records: records,
      workspaces: MemoryWorkspaces(),
      spawner: spawner,
      secrets: [secret],
    )
    let notes = try await cleanup.clean(
      record.id,
      ending: Ending(state: .succeeded, at: Date()),
      processObserved: true,
      containment: .clean,
    )
    #expect(notes.contains("teardown hook exit: 7"))
    let dir = root.appending(path: "dispatches/" + record.id.value)
    let out = try Data(contentsOf: dir.appending(path: "teardown.stdout.log"))
    let err = try Data(contentsOf: dir.appending(path: "teardown.stderr.log"))
    #expect(out.count == 65536)
    #expect(!String(decoding: out + err, as: UTF8.self).contains(secret))
    #expect(String(decoding: err, as: UTF8.self).contains("redacted"))
    let page = try await FileOutputStore(root: root).readSource(.teardown, of: record.id)
    #expect(page.bytes == out + err)
  }

  // @use-case:end workers.workspace.teardown-output-is-retained#unit-tests.bounded-redacted-streams

  // @use-case:workers.workspace.teardown-output-is-retained#unit-tests.dispatch-output-reads-teardown
  @Test func `dispatch output reads teardown`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    try await rig.stage.records.recordTeardown(
      ToolsRig.record.id,
      stdout: Data("out".utf8),
      stderr: Data("err".utf8),
    )
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_output" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "teardown",
      "view": "text",
    ])
    #expect(result.value["structuredContent"]["text"] == "outerr")
    #expect(result.value["structuredContent"]["source"] == "teardown")
    await rig.close()
  }
  // @use-case:end workers.workspace.teardown-output-is-retained#unit-tests.dispatch-output-reads-teardown
}
