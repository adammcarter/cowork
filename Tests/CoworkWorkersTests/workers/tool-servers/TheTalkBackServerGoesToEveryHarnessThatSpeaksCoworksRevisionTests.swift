import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Every worker whose harness speaks the revision cowork serves is handed the
/// built-in worker server, which serves ask_parent, tell_parent and finish for
/// its own dispatch, whether or not the dispatch named a server of its own: on
/// every row and route that can carry one. A harness on another revision, or
/// none declared, is never handed it.
@Suite(
  "workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision",
  .timeLimit(.minutes(1)),
)
struct TheTalkBackServerGoesToEveryHarnessThatSpeaksCoworksRevisionTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-flag-row-naming-nothing-gets-the-worker-server-alone
  @Test func `a flag row naming nothing gets the built-in worker server alone`() throws {
    let handover = try resolve([], row: Self.flagRow())
    #expect(handover.servers.map(\.name) == ["worker"])
    #expect(handover.file == nil)
    #expect(handover.arguments == [
      "--mcp-config", "{mcp_config}",
      "--allowed-tools", "mcp__worker",
    ])
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-flag-row-naming-nothing-gets-the-worker-server-alone

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.codex-s-shape-naming-nothing-gets-the-worker-server-alone
  @Test func `codex's shape naming nothing gets the built-in worker server alone`() throws {
    let handover = try resolve([], row: Self.codexRow())
    #expect(handover.arguments == [
      "-c", "mcp_servers.worker.command=\"/opt/cowork\"",
      "-c", "mcp_servers.worker.args=[\"worker\"]",
    ])
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.codex-s-shape-naming-nothing-gets-the-worker-server-alone

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-file-row-in-a-provisioned-workspace-gets-the-worker-server-alone
  @Test(arguments: [
    ToolServerFileFormat.mcpServersJSON,
    .mcpServersTOML,
  ])
  func `a file row in a provisioned workspace gets a file holding the worker server alone`(
    _ format: ToolServerFileFormat,
  ) throws {
    let handover = try resolve([], row: Self.fileRow(format), provisioned: true)
    let file = try #require(handover.file)
    #expect(handover.servers.map(\.name) == ["worker"])
    #expect(handover.arguments.isEmpty)
    #expect(file.contents == ToolServerDocument.render(handover.servers, as: format))
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-file-row-in-a-provisioned-workspace-gets-the-worker-server-alone

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-row-with-no-carrier-naming-nothing-gets-nothing-unrefused
  @Test func `a row with no carrier naming nothing gets nothing and is not refused`() throws {
    #expect(try resolve([], row: Self.bareRow()) == .none)
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-row-with-no-carrier-naming-nothing-gets-nothing-unrefused

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-file-row-in-the-caller-s-workspace-naming-nothing-gets-nothing
  @Test(arguments: [
    ToolServerFileFormat.mcpServersJSON,
    .mcpServersTOML,
  ])
  func `a file row in a workspace cowork did not make gets nothing and is not refused`(
    _ format: ToolServerFileFormat,
  ) throws {
    #expect(try resolve([], row: Self.fileRow(format), provisioned: false) == .none)
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-file-row-in-the-caller-s-workspace-naming-nothing-gets-nothing

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-harness-on-another-revision-is-never-handed-the-worker-server
  @Test(arguments: [
    nil,
    "2025-06-18",
    "2025-11-25",
  ] as [String?])
  func `a harness on another revision, or none declared, is never handed the worker server`(
    _ revision: String?,
  ) throws {
    let rows = [
      Self.flagRow(),
      Self.codexRow(),
      Self.fileRow(.mcpServersJSON),
      Self.fileRow(.mcpServersTOML),
    ]
    for row in rows.map({ $0.declaring(revision) }) {
      #expect(try resolve([], row: row, provisioned: true) == .none)

      let named = try resolve([.init(name: "oyster")], row: row, provisioned: true)
      #expect(named.servers.map(\.name) == ["oyster"])
      #expect(!named.arguments.contains { $0.contains("worker") })
      #expect(named.file.map { !$0.contents.contains("worker") } ?? true)
    }
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-harness-on-another-revision-is-never-handed-the-worker-server

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.each-shipped-template-declares-the-revision-its-harness-opens-with
  @Test(arguments: [
    ("claude", "2026-07-28"),
    ("opencode", "2026-07-28"),
    ("codex", "2025-06-18"),
    ("cursor", "2025-11-25"),
  ])
  func `each shipped template declares the revision its harness was measured opening with`(
    _ name: String,
    _ revision: String,
  ) throws {
    #expect(try Self.templateRow(name).mcpProtocol == revision)
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.each-shipped-template-declares-the-revision-its-harness-opens-with

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.fresh-and-resumed-launches-carry-the-worker-server-for-this-dispatch
  @Test(arguments: [
    false,
    true,
  ])
  func `fresh and resumed launches carry the worker server for this dispatch`(
    _ resumed: Bool,
  ) async throws {
    let records = MemoryRecordStore()
    let spawner = MockSpawner(fallback: .init())
    let launcher = Self.launcher(row: Self.codexRow(), records: records, spawner: spawner)
    let handle = try await launcher.launch(
      Self.request(resume: resumed ? "thread-id" : nil),
      as: "c",
    )
    _ = try await handle.settled()

    let spec = try #require(await spawner.specs.first)
    Self.expectTheWorkerServerAlone(in: spec)
    #expect(await records.read(Self.id)?.launchFacts?.toolServers.isEmpty == true)
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.fresh-and-resumed-launches-carry-the-worker-server-for-this-dispatch

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-journal-conversation-carries-the-worker-server-for-this-dispatch
  @Test func `a journal conversation carries the worker server for this dispatch`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    var row = Self.codexRow()
    row.args = []
    row.session = Session(
      protocolName: .streamJSON,
      args: ["--session"],
      driver: "cowork-session-v1",
    )
    let launcher = Self.launcher(
      row: row,
      records: records,
      output: FileOutputStore(root: root.url),
      files: nil,
      spawner: spawner,
    )
    let handle = try await launcher.launch(Self.request(conversation: .streamJSON), as: "c")

    let spec = try #require(await spawner.specs.first)
    #expect(spec.environment["COWORK_DECLARE_TOKEN"] != nil)
    Self.expectTheWorkerServerAlone(in: spec)
    await handle.cancel()
  }

  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.a-journal-conversation-carries-the-worker-server-for-this-dispatch

  // @use-case:workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.every-turn-of-a-resume-per-turn-session-carries-the-worker-server
  @Test func `every turn of a resume-per-turn session carries the worker server`() async throws {
    let records = MemoryRecordStore()
    let spawner = MockSpawner(fallback: .init(stdout: Data("{\"session_id\":\"handle-1\"}\n".utf8)))
    var row = Self.codexRow()
    row.continuationField = "session_id"
    row.session = Session(
      protocolName: .streamJSON,
      args: [],
      resumeArgs: [
        "{resume}",
        "{task}",
      ],
      driver: "resume-per-turn",
    )
    let launcher = Self.launcher(row: row, records: records, spawner: spawner)
    let handle = try await launcher.launch(Self.request(conversation: .streamJSON), as: "c")
    try #require(await records.until { records in
      let journal = records.read(Self.id)?.conversation
      return journal?.phase == .awaiting && journal?.turn == 1
    })

    _ = try await records.converse(Self.id, .reply(expected: 1, text: "next"))
    try await (handle as? any ConversationInput)?.send(ConversationFrame(turn: 2, message: "next"))
    await spawner.spawned(2)

    let specs = await spawner.specs
    #expect(specs.count == 2)
    for spec in specs {
      Self.expectTheWorkerServerAlone(in: spec)
    }
    #expect(specs.last?.arguments.suffix(2) == ["handle-1", "next"])
    await (handle as? any ConversationInput)?.closeInput()
  }
  // @use-case:end workers.tool-servers.the-talk-back-server-goes-to-every-harness-that-speaks-coworks-revision#unit-tests.every-turn-of-a-resume-per-turn-session-carries-the-worker-server
}

// MARK: - Helpers

private extension TheTalkBackServerGoesToEveryHarnessThatSpeaksCoworksRevisionTests {
  static let id = DaemonStage.id(82)
  static let routing = ["COWORK_CONFIG": "/cowork/config.toml", "COWORK_RECORDS": "/cowork/records"]

  static let declared: [String: any ToolServerDescribing] = [
    "oyster": ToolServer(command: "/usr/bin/node", args: ["/opt/oyster"]),
  ]

  /// The worker server's flags, in codex's shape, and no other server's: its
  /// environment names this dispatch and the routing the daemon supplied.
  static func expectTheWorkerServerAlone(in spec: ProcessSpec) {
    let settings = spec.arguments.filter { $0.hasPrefix("mcp_servers.") }
    #expect(settings.allSatisfy { $0.hasPrefix("mcp_servers.worker.") })
    #expect(settings.contains("mcp_servers.worker.command=\"/opt/cowork\""))
    #expect(settings.contains("mcp_servers.worker.args=[\"worker\"]"))
    #expect(settings.contains("mcp_servers.worker.env.COWORK_DISPATCH_ID=\"\(id.value)\""))
    #expect(settings.contains("mcp_servers.worker.env.COWORK_RECORDS=\"/cowork/records\""))
  }

  static func request(
    resume: String? = nil,
    conversation: ConversationMode? = nil,
  ) -> LaunchRequest {
    LaunchRequest(
      id: id,
      intent: "talk back",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first", resume: resume),
      conversation: conversation,
    )
  }

  static func launcher(
    row: CLI,
    records: any RecordStoring,
    output: (any OutputStoring)? = nil,
    files: (any LaunchFileWriting)? = MemoryLaunchFiles(),
    spawner: any ProcessSpawning,
  ) -> Launcher {
    Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output ??
        MemoryOutputStore(records: records as? MemoryRecordStore ?? MemoryRecordStore()),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      workerRouting: routing,
      files: files,
      clock: ManualClock(),
      identifying: MockStatedProcessIdentity(nil),
    )
  }

  /// The row a shipped template declares, loaded as a user's configuration would be.
  static func templateRow(_ name: String) throws -> CLI {
    let url = PackageRoot.url.appending(path: "templates/\(name).toml.template")
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = try TOMLDocumentReader().read("schema = 1\n" + text)
    let outcome = V1Loader().load(document)
    let configuration = try #require(outcome.configuration, "\(outcome)")
    return try #require(configuration.clis[name] as? CLI)
  }

  static func bareRow() -> CLI {
    CLI(
      executable: "/bin/c",
      args: ["{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    ).declaring(ToolServerRevision.served)
  }

  static func flagRow() -> CLI {
    var row = bareRow()
    row.mcpArgs = ["--mcp-config", "{mcp_config}"]
    row.mcpServerArgs = ["--allowed-tools", "mcp__{mcp_name}"]
    return row
  }

  static func codexRow() -> CLI {
    var row = bareRow()
    row.mcpServerArgs = [
      "-c", "mcp_servers.{mcp_name}.command={mcp_command}",
      "-c", "mcp_servers.{mcp_name}.args={mcp_arguments}",
    ]
    row.mcpEnvArgs = ["-c", "mcp_servers.{mcp_name}.env.{mcp_env_key}={mcp_env_value}"]
    row.resumeArgs = ["resume", "{resume}", "{task}"]
    return row
  }

  static func fileRow(_ format: ToolServerFileFormat) -> CLI {
    var row = bareRow()
    row.mcpFile = format == .mcpServersJSON ? ".cursor/mcp.json" : ".grok/config.toml"
    row.mcpFileFormat = format
    return row
  }

  func resolve(
    _ requests: [ToolServerRequest],
    row: CLI,
    provisioned: Bool = false,
  ) throws(ToolServerRefusal) -> ToolServerHandover {
    try resolver.resolve(
      requests,
      for: row,
      declared: Self.declared,
      values: TokenValues(),
      workspaceProvisioned: provisioned,
    )
  }
}
