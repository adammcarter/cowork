import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// An ACP row's arguments carry no servers; its session/new does, in ACP's
/// stdio shape, and every ACP agent must accept a stdio server there.
@Suite(
  "workers.tool-servers.an-acp-session-is-handed-the-talk-back-server",
  .timeLimit(.minutes(1)),
)
struct AnAcpSessionIsHandedTheTalkBackServerTests {
  // @use-case:workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.session-new-names-the-servers-in-acp-s-stdio-shape
  @Test func `session/new names the servers it is given in ACP's stdio shape`() async throws {
    let worker = MockProtocolWorker()
    let driver: any SessionResultReading = ACPSessionDriver(
      task: "first",
      cwd: "/tmp",
      servers: [ResolvedToolServer(
        name: "worker",
        command: "/opt/cowork",
        args: ["worker"],
        environment: ["COWORK_RECORDS": "/r", "COWORK_DISPATCH_ID": "d_1"],
      )],
    )

    _ = try await driver.receive(
      Data(#"{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":1}}"#.utf8) + Data([10]),
      current: worker,
    )

    let new = try #require(await worker.writes.first)
    #expect(try Self.servers(in: new) == [Self.Entry(
      name: "worker",
      command: "/opt/cowork",
      args: ["worker"],
      env: [
        .init(name: "COWORK_DISPATCH_ID", value: "d_1"),
        .init(name: "COWORK_RECORDS", value: "/r"),
      ],
    )])
  }

  // @use-case:end workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.session-new-names-the-servers-in-acp-s-stdio-shape

  // @use-case:workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.an-acp-session-naming-nothing-is-handed-the-worker-server
  @Test func `an ACP session naming nothing is handed the worker server for its dispatch`(
  ) async throws {
    let records = MemoryRecordStore()
    let spawner = MockProgramSpawner(fallback: Self.agent)
    let launcher = Self.launcher(records: records, spawner: spawner)
    let workspace = try TemporaryRoot()

    let handle = try await launcher.launch(LaunchRequest(
      id: Self.id,
      intent: "acp talk back",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first", workspace: workspace.url.path),
      conversation: .streamJSON,
    ), as: "c")
    try #require(await records.until { records in
      records.read(Self.id)?.conversation?.phase == .awaiting
    })

    let process = try #require(await spawner.handles.first)
    let lines = await process.written.split(separator: 10).map { Data($0) }
    let new = try #require(lines
      .first { String(decoding: $0, as: UTF8.self).contains("session/new") })
    #expect(try Self.servers(in: new) == [Self.Entry(
      name: "worker",
      command: "/opt/cowork",
      args: ["worker"],
      env: [
        .init(name: "COWORK_CONFIG", value: "/cowork/config.toml"),
        .init(name: "COWORK_DISPATCH_ID", value: Self.id.value),
        .init(name: "COWORK_RECORDS", value: "/cowork/records"),
      ],
    )])
    await (handle as? any ConversationInput)?.closeInput()
    #expect(try await handle.settled().state == .succeeded)
  }

  // @use-case:end workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.an-acp-session-naming-nothing-is-handed-the-worker-server

  // @use-case:workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.an-acp-session-naming-a-server-is-refused-before-anything-starts
  @Test func `an ACP session naming a server is refused before anything starts`() async throws {
    let records = MemoryRecordStore()
    let spawner = MockProgramSpawner(fallback: Self.agent)
    let launcher = Self.launcher(records: records, spawner: spawner)

    await #expect(throws: LaunchRefusal.self) {
      try await launcher.launch(LaunchRequest(
        id: Self.id,
        intent: "acp talk back",
        origin: Origin(session: "session"),
        invocation: InvocationRequest(task: "first"),
        toolServers: [ToolServerRequest(name: "oyster")],
        conversation: .streamJSON,
      ), as: "c")
    }
    #expect(await spawner.specs.isEmpty)
  }

  // @use-case:end workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.an-acp-session-naming-a-server-is-refused-before-anything-starts

  // @use-case:workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.an-agent-on-another-revision-is-handed-no-server
  @Test(arguments: [
    nil,
    "2025-06-18",
  ] as [String?])
  func `an agent on another revision, or none declared, is handed no server`(
    _ revision: String?,
  ) async throws {
    let records = MemoryRecordStore()
    let spawner = MockProgramSpawner(fallback: Self.agent)
    let launcher = Self.launcher(records: records, spawner: spawner, revision: revision)
    let workspace = try TemporaryRoot()

    let handle = try await launcher.launch(LaunchRequest(
      id: Self.id,
      intent: "acp talk back",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first", workspace: workspace.url.path),
      conversation: .streamJSON,
    ), as: "c")
    try #require(await records.until { records in
      records.read(Self.id)?.conversation?.phase == .awaiting
    })

    let process = try #require(await spawner.handles.first)
    let lines = await process.written.split(separator: 10).map { Data($0) }
    let new = try #require(lines
      .first { String(decoding: $0, as: UTF8.self).contains("session/new") })
    #expect(try Self.servers(in: new).isEmpty)
    let prompt = try #require(lines
      .first { String(decoding: $0, as: UTF8.self).contains("session/prompt") })
    let text = String(decoding: prompt, as: UTF8.self)
    #expect(!text.contains("tell_parent"))
    #expect(text.contains("report it in your final answer and stop"))
    await (handle as? any ConversationInput)?.closeInput()
    #expect(try await handle.settled().state == .succeeded)
  }
  // @use-case:end workers.tool-servers.an-acp-session-is-handed-the-talk-back-server#unit-tests.an-agent-on-another-revision-is-handed-no-server
}

// MARK: - Helpers

private extension AnAcpSessionIsHandedTheTalkBackServerTests {
  static let id = DaemonStage.id(83)

  /// One entry of session/new's mcpServers, as ACP spells a stdio server.
  struct Entry: Decodable, Equatable {
    struct Variable: Decodable, Equatable {
      let name: String
      let value: String
    }

    let name: String
    let command: String
    let args: [String]
    let env: [Variable]
  }

  struct Frame: Decodable {
    struct Parameters: Decodable {
      let mcpServers: [Entry]
    }

    let method: String
    let params: Parameters
  }

  static func servers(in line: Data) throws -> [Entry] {
    let frame = try JSONDecoder().decode(Frame.self, from: line)
    #expect(frame.method == "session/new")
    return frame.params.mcpServers
  }

  /// An ACP agent that negotiates, opens a session and answers each prompt.
  static let agent: MockProgramHandle.Program = { process in
    guard await process.readLine() != nil else { return .exited(10) }
    await process.say(line(#"{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":1}}"#))
    guard await process.readLine() != nil else { return .exited(11) }
    await process.say(line(#"{"jsonrpc":"2.0","id":1,"result":{"sessionId":"s"}}"#))
    var prompt = 1
    while await process.readLine() != nil {
      prompt += 1
      await process
        .say(line(#"{"jsonrpc":"2.0","id":\#(prompt),"result":{"stopReason":"end_turn"}}"#))
    }
    return .exited(0)
  }

  static func line(_ text: String) -> Data {
    Data((text + "\n").utf8)
  }

  static func launcher(
    records: MemoryRecordStore,
    spawner: any ProcessSpawning,
    revision: String? = ToolServerRevision.served,
  ) -> Launcher {
    var row = LaunchStage.minimalRow().declaring(revision)
    row.output = .streamJSONResult
    row.session = Session(protocolName: .acp, args: [], driver: "acp", turnSeconds: 5)
    return Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .detached),
        clis: ["c": row],
        servers: ["oyster": ToolServer(command: "/usr/bin/node")],
      ),
      records: records,
      output: MemoryOutputStore(records: records),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      workerRouting: ["COWORK_CONFIG": "/cowork/config.toml", "COWORK_RECORDS": "/cowork/records"],
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
      identifying: MockStatedProcessIdentity(nil),
    )
  }
}
