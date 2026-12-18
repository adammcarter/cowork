import CoworkConfig
import CoworkDaemon
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords
@testable import CoworkTools

extension NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.stored-text-is-not-served
  @Test
  func `a launch refused for an unreadable credential file is read back as its word only`(
  ) async throws {
    let stage = try DaemonStage(afterwards: .loads(MockScriptedConfiguration.oneRow(
      Self.credentialRow(),
    )))
    let envPath = try Self.unreadableCredentials(beside: stage.configurationPath)
    let rig = try await WriteToolsRig.open(stage: stage)

    let writes = writeTools(daemon: rig.client, session: "s_one")
    let started = await Self.call(
      "dispatch_start",
      in: writes,
      ["backend": "c", "task": "Work", "intent": "Refuse the launch", "workspace": .null],
    )
    let id = try #require(try await stage.records.list().first?.id)
    let read = try await Self.everyRead(of: id, through: rig)

    #expect(started.value["isError"] == true)
    #expect(read.status.value["structuredContent"]["reason"] == "credential_source")
    #expect(
      Self.storedText(read.list).contains(id.value),
      "the list holds the dispatch: \(Self.storedText(read.list))",
    )
    for answer in [started, read.status, read.list, read.output, read.task] {
      let text = Self.storedText(answer)
      #expect(!text.contains(envPath), "a client read the credential file's path: \(text)")
      #expect(!text.contains("denied"), "a client read the system's text: \(text)")
    }
    let stored = try #require(try await stage.records.read(id)?.ending)
    #expect(stored.reason == "credential_source")
    #expect(stored.detail?.contains(envPath) == true, "the text is kept beside the word")
    await rig.close()
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.stored-text-is-not-served

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-old-record-is-served-as-stored
  @Test
  func `a record written before words were stored still reads, and is served as it was stored`(
  ) async throws {
    let memory = MemoryRecordStore()
    let old = try Self.oldBuildRecord()
    try await memory.create(old)
    let rig = try await WriteToolsRig.open(stage: DaemonStage(over: memory))

    let status = await Self.call(
      "dispatch_status",
      in: readTools(daemon: rig.client, session: "s_one"),
      ["id": .string(old.id.value)],
    )

    #expect(status.value["structuredContent"]["reason"] == .string(Self.oldReason))
    #expect(status.value["structuredContent"]["settlement-fault"] == .string(Self.oldFault))
    await rig.close()
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-old-record-is-served-as-stored
}

private extension NoFailureDetailReachesTheClientTests {
  static let oldReason = "spawn failed: /Users/someone/bin/worker: Permission denied"
  static let oldFault = "output could not be completed: unwritable(/Users/someone/out)"
  static let storedTask = "c3RvcmVkLXRleHQtdGFzaw"

  /// What a client reads of one dispatch: its status, a list page, its
  /// output and a task's answer watching it.
  struct StoredReads {
    let status: ToolResult
    let list: ToolResult
    let output: ToolResult
    let task: ToolResult
  }

  static func credentialRow() -> CLI {
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "KEY")
    return row
  }

  /// A credential file beside the configuration that its owner cannot read.
  static func unreadableCredentials(beside configuration: String) throws -> String {
    let path = URL(fileURLWithPath: configuration).deletingLastPathComponent()
      .appending(path: ".env").path(percentEncoded: false)
    try Data("KEY=value\n".utf8).write(to: URL(fileURLWithPath: path))
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
    return path
  }

  static func everyRead(of id: DispatchID, through rig: WriteToolsRig) async throws -> StoredReads {
    let reads = readTools(daemon: rig.client, session: "s_one")
    let status = await call("dispatch_status", in: reads, ["id": .string(id.value)])
    let list = await call("dispatch_list", in: reads, ["scope": "global"])
    let output = await call("dispatch_output", in: reads, ["id": .string(id.value)])
    _ = try await rig.client.call(.noteTask(
      request: "note",
      task: storedTask,
      dispatch: id,
      watch: .launch,
    ))
    let session = ToolSession(
      daemon: rig.client,
      hello: ToolsRig.hello,
      acknowledgingRenderedMessages: false,
      resolvingTasks: TaskNoteResolver(daemon: rig.client),
      failures: MemoryFailureReporter(),
    )
    let task = switch await session.watchedTask(storedTask) {
    case let .ended(value, _): ToolResult(fields: value)
    default: ToolResult(message: "the task did not end")
    }
    return StoredReads(status: status, list: list, output: output, task: task)
  }

  static func call(
    _ name: String,
    in handlers: [any ToolHandling],
    _ arguments: JSON,
  ) async -> ToolResult {
    guard let handler = handlers.first(where: { $0.name == name }) else {
      return ToolResult(message: "no tool \(name)")
    }
    return await handler.call(arguments: arguments)
  }

  /// A record as the build before this one wrote it: its reason and its
  /// settlement fault are text, and there is nothing beside them.
  static func oldBuildRecord() throws -> Record {
    let json = """
    {"backend":"c","id":"\(DaemonStage.id(7).value)","intent":"Old work",\
    "origin":{"host":"h","session":"s_one"},"startedAt":"2026-01-01T00:00:00Z",\
    "ending":{"state":"failed","at":"2026-01-01T00:00:01Z","reason":"\(oldReason)"},\
    "completion":{"at":"2026-01-01T00:00:02Z","processObserved":false,"notes":[]},\
    "settlementFault":"\(oldFault)"}
    """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = RecordDates.decoding
    return try decoder.decode(Record.self, from: Data(json.utf8))
  }

  static func storedText(_ result: ToolResult) -> String {
    (try? result.value.bytes()).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }
}
