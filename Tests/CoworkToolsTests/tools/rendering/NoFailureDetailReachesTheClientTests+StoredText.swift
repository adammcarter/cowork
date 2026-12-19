import CoworkConfig
import CoworkContract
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
    #expect(read.task
      .value["structuredContent"]["structuredContent"]["reason"] == "credential_source")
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

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-replaced-executable-reads-alike-everywhere
  @Test
  func `a replaced executable reads executable_replaced alike on every surface`(
  ) async throws {
    let root = try TemporaryRoot()
    let program = root.url.appending(path: "worker").path(percentEncoded: false)
    try Self.plant(program, impostor: false)
    let stage = try DaemonStage(afterwards: .loads(Self.admitting(program)))
    try Self.plant(program, impostor: true)
    let rig = try await WriteToolsRig.open(stage: stage)
    let writes = writeTools(daemon: rig.client, session: "s_one")
    let start = try #require(writes.first { $0.name == "dispatch_start" } as? any TaskAdmitting)

    let called = await start.call(arguments: Self.impostorLaunch)
    guard case let .answered(asTask) = await start.admit(arguments: Self.impostorLaunch) else {
      Issue.record("the refused launch was admitted as a task")
      await rig.close()
      return
    }
    let ids = try await stage.records.list().map(\.id)
    let reads = readTools(daemon: rig.client, session: "s_one")
    var statuses: [ToolResult] = []
    for id in ids {
      await statuses.append(Self.call("dispatch_status", in: reads, ["id": .string(id.value)]))
    }
    var endings: [Ending] = []
    for id in ids {
      try await endings.append(#require(stage.records.read(id)?.ending))
    }

    let watched = try await Self.everyRead(of: #require(ids.first), through: rig)
    let texts = [called, asTask].map { $0.value["content"][0]["text"].string ?? "" }
    #expect(ids.count == 2)
    #expect(Set(texts) == Set(ids.map { "fault: executable_replaced id=" + $0.value }), "\(texts)")
    #expect(statuses.allSatisfy {
      $0.value["structuredContent"]["reason"] == "executable_replaced"
    })
    #expect(endings.allSatisfy { $0.reason == "executable_replaced" })
    #expect(
      watched.task
        .value["structuredContent"]["structuredContent"]["reason"] == "executable_replaced",
      "\(Self.storedText(watched.task))",
    )
    #expect(endings.allSatisfy { $0.detail == program }, "the path alone is kept beside the word")
    for answer in [called, asTask, watched.task, watched.list, watched.output] + statuses {
      let text = Self.storedText(answer)
      #expect(!text.contains(program), "a client read the replaced file's path: \(text)")
      #expect(!text.contains("executableReplaced"), "a client read Swift's spelling: \(text)")
    }
    await rig.close()
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-replaced-executable-reads-alike-everywhere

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
  static let impostorLaunch: JSON = [
    "backend": "c", "task": "Work", "intent": "Refuse the impostor", "workspace": .null,
  ]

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

  /// The admitted image at `path`, or an impostor with other bytes at a new
  /// inode, as a package upgrade leaves it. Neither is ever run.
  static func plant(_ path: String, impostor: Bool) throws {
    try? FileManager.default.removeItem(atPath: path)
    try Data((impostor ? "impostor image\n" : "admitted image\n").utf8)
      .write(to: URL(fileURLWithPath: path))
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
  }

  /// A configuration loaded the way a real one is, so its row records which
  /// file was at `program` when it was admitted.
  static func admitting(_ program: String) throws -> any ConfigurationDescribing {
    try #require(V1Loader().load([
      "schema": .integer(1),
      "cli": .table(["c": .table([
        "executable": .string(program),
        "args": .array([.string("{task}")]),
        "task_delivery": .string("argv"),
        "approval": .string("auto"),
        "output": .string("raw"),
        "verdict": .string("exit_code"),
      ])]),
    ]).configuration)
  }

  static func everyRead(of id: DispatchID, through rig: WriteToolsRig) async throws -> StoredReads {
    let reads = readTools(daemon: rig.client, session: "s_one")
    let status = await call("dispatch_status", in: reads, ["id": .string(id.value)])
    let list = await call("dispatch_list", in: reads, ["scope": "global"])
    let output = await call("dispatch_output", in: reads, ["id": .string(id.value)])
    let noted = try await rig.client.call(.noteTask(
      request: "note",
      task: storedTask,
      dispatch: id,
      watch: .launch,
    ))
    guard case .taskNote = noted else {
      Issue.record("the task was not noted: \(noted)")
      return StoredReads(
        status: status,
        list: list,
        output: output,
        task: ToolFailure(.toolUnknown, "").result,
      )
    }
    let session = ToolSession(
      daemon: rig.client,
      hello: ToolsRig.hello,
      acknowledgingRenderedMessages: false,
      resolvingTasks: TaskNoteResolver(daemon: rig.client),
      failures: MemoryFailureReporter(),
    )
    let task = switch await session.watchedTask(storedTask) {
    case let .ended(value, _): ToolResult(fields: value)
    default: ToolFailure(.toolUnknown, "the task did not end").result
    }
    return StoredReads(status: status, list: list, output: output, task: task)
  }

  static func call(
    _ name: String,
    in handlers: [any ToolHandling],
    _ arguments: JSON,
  ) async -> ToolResult {
    guard let handler = handlers.first(where: { $0.name == name }) else {
      return ToolFailure(.toolUnknown, "no tool \(name)").result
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
