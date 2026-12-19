import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A row whose program reads its servers from configuration content in one
/// environment variable gets them there, beside the row's own base object, as
/// one JSON document: nothing on disk, nothing in argv, in any workspace.
@Suite(
  "workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable",
  .timeLimit(.minutes(1)),
)
struct AVariableRowGetsItsServersInOneEnvironmentVariableTests {
  let resolver: any ToolServerResolving = ToolServerResolver(
    coworkExecutable: "/opt/cowork",
    builtInEnvironment: ["COWORK_DISPATCH_ID": "d-1"],
  )

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.the-variable-holds-the-base-and-the-servers-in-any-workspace
  @Test(arguments: [
    true,
    false,
  ])
  func `the variable holds the base and the servers, worker first, in either workspace`(
    _ provisioned: Bool,
  ) throws {
    let handover = try resolve(
      [.init(name: "oyster")],
      row: Self.variableRow(),
      provisioned: provisioned,
    )

    #expect(handover.arguments.isEmpty)
    #expect(handover.file == nil)
    #expect(Array(handover.environment.keys) == ["HARNESS_CONFIG_CONTENT"])
    let document = try Self.object(handover.environment["HARNESS_CONFIG_CONTENT"])
    #expect(document["permissions"] as? [[String: String]] == [
      ["action": "subagent", "resource": "*", "effect": "deny"],
    ])
    let mcp = try #require(document["mcp"] as? [String: Any])
    let servers = try #require(mcp["servers"] as? [String: [String: Any]])
    #expect(Set(servers.keys) == ["worker", "oyster"])
    #expect(servers["worker"]?["type"] as? String == "local")
    #expect(servers["worker"]?["command"] as? [String] == ["/opt/cowork", "worker"])
    #expect(servers["worker"]?["environment"] as? [String: String] == ["COWORK_DISPATCH_ID": "d-1"])
    #expect(servers["oyster"]?["command"] as? [String] == ["/usr/bin/node", "/opt/oyster"])
    #expect(handover.servers.map(\.name) == ["worker", "oyster"])
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.the-variable-holds-the-base-and-the-servers-in-any-workspace

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.the-mcp-servers-shape-is-rendered-too
  @Test func `the mcpServers shape puts the servers under mcpServers beside the base`() throws {
    var row = Self.variableRow()
    row.mcpVariableFormat = .mcpServersJSON
    let handover = try resolve([], row: row)

    let document = try Self.object(handover.environment["HARNESS_CONFIG_CONTENT"])
    let servers = try #require(document["mcpServers"] as? [String: [String: Any]])
    #expect(servers["worker"]?["command"] as? String == "/opt/cowork")
    #expect(servers["worker"]?["args"] as? [String] == ["worker"])
    #expect(document["permissions"] != nil)
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.the-mcp-servers-shape-is-rendered-too

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.an-older-harness-still-gets-the-base-alone
  @Test(arguments: [
    nil,
    "2025-06-18",
  ] as [String?])
  func `a harness on another revision naming nothing still gets the row's base, with no servers`(
    _ revision: String?,
  ) throws {
    let handover = try resolve([], row: Self.variableRow().declaring(revision))

    #expect(handover.servers.isEmpty)
    let document = try Self.object(handover.environment["HARNESS_CONFIG_CONTENT"])
    #expect(document["permissions"] != nil)
    let mcp = try #require(document["mcp"] as? [String: Any])
    #expect((mcp["servers"] as? [String: Any])?.isEmpty == true)
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.an-older-harness-still-gets-the-base-alone

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.hostile-values-survive-the-document
  @Test func `hostile values come back exactly as given`() throws {
    let hostile = "a\"b\\c\nd}{e]["
    let declared: [String: any ToolServerDescribing] = [
      hostile: ToolServer(
        command: "/bin/\(hostile)",
        args: [hostile],
        environment: ["KEY": hostile],
      ),
    ]
    let handover = try resolver.resolve(
      [.init(name: hostile)],
      for: Self.variableRow(),
      declared: declared,
      values: TokenValues(),
      workspaceProvisioned: false,
    )

    let document = try Self.object(handover.environment["HARNESS_CONFIG_CONTENT"])
    let mcp = try #require(document["mcp"] as? [String: Any])
    let servers = try #require(mcp["servers"] as? [String: [String: Any]])
    let server = try #require(servers[hostile])
    #expect(server["command"] as? [String] == ["/bin/\(hostile)", hostile])
    #expect(server["environment"] as? [String: String] == ["KEY": hostile])
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.hostile-values-survive-the-document

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.an-unusable-variable-is-refused-by-name
  @Test(arguments: [
    "lower_case",
    "A.B",
    "PATH",
    "HOME",
    "DYLD_INSERT_LIBRARIES",
  ])
  func `a variable cowork cannot set is refused by name before anything starts`(
    _ name: String,
  ) {
    var row = Self.variableRow()
    row.mcpVariable = name
    #expect(throws: ToolServerRefusal.unusableVariable(name)) {
      try resolve([], row: row)
    }
  }

  @Test(arguments: [
    "not json",
    "[1, 2]",
    "{\"mcp\": {\"servers\": {\"extra\": {}}}}",
  ])
  func `a base that is not an object leaving the servers key to cowork is refused`(
    _ base: String,
  ) {
    var row = Self.variableRow()
    row.mcpVariableBase = base
    #expect(throws: ToolServerRefusal.unusableVariable("HARNESS_CONFIG_CONTENT")) {
      try resolve([], row: row)
    }
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.an-unusable-variable-is-refused-by-name

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.every-launch-carries-the-variable-and-no-server-flags
  @Test(arguments: [
    false,
    true,
  ])
  func `fresh and resumed launches carry the variable for this dispatch, set last`(
    _ resumed: Bool,
  ) async throws {
    let records = MemoryRecordStore()
    let spawner = MockSpawner(fallback: .init())
    var row = Self.variableRow()
    row.environment = ["HARNESS_QUIET": "1"]
    row.resumeArgs = ["--session", "{resume}"]
    let launcher = Self.launcher(row: row, records: records, spawner: spawner)
    let handle = try await launcher.launch(Self.request(resume: resumed ? "s-1" : nil), as: "c")
    _ = try await handle.settled()

    let spec = try #require(await spawner.specs.first)
    try Self.expectTheVariable(in: spec)
    #expect(spec.environment["HARNESS_QUIET"] == "1")
  }

  @Test func `every turn of a resume-per-turn session carries the variable`() async throws {
    let records = MemoryRecordStore()
    let spawner = MockSpawner(fallback: .init(stdout: Data("{\"session_id\":\"handle-1\"}\n".utf8)))
    var row = Self.variableRow()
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
      try Self.expectTheVariable(in: spec)
    }
    await (handle as? any ConversationInput)?.closeInput()
  }

  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.every-launch-carries-the-variable-and-no-server-flags

  // @use-case:workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.the-shipped-opencode-template-carries-the-worker-server-locked-down
  @Test func `the shipped opencode template runs standalone with only flags opencode knows`(
  ) throws {
    let row = try Self.templateRow("opencode")

    #expect(row.args.prefix(2) == ["run", "--standalone"])
    let flags = row.args + (row.workspaceArgs ?? []) + (row.effortArgs ?? [])
    #expect(!flags.contains("--dir"))
    #expect(!flags.contains("--variant"))
    #expect(row.environment["OPENCODE_DISABLE_PROJECT_CONFIG"] == "1")
    #expect(row.isolation?.variable == "XDG_CONFIG_HOME")
  }

  @Test func `the shipped opencode template hands the worker server alone, locked down`() throws {
    let row = try Self.templateRow("opencode")
    let handover = try resolve([], row: row)

    #expect(handover.servers.map(\.name) == ["worker"])
    #expect(handover.arguments.isEmpty)
    #expect(handover.file == nil)
    let document = try Self.object(handover.environment["OPENCODE_CONFIG_CONTENT"])
    let mcp = try #require(document["mcp"] as? [String: Any])
    let servers = try #require(mcp["servers"] as? [String: [String: Any]])
    #expect(Array(servers.keys) == ["worker"])
    let denied = (document["permissions"] as? [[String: String]] ?? [])
      .filter { $0["effect"] == "deny" && $0["resource"] == "*" }
      .compactMap { $0["action"] }
    #expect(Set(denied) == ["subagent", "execute", "opencode_*", "automation_*", "question"])
  }
  // @use-case:end workers.tool-servers.a-variable-row-gets-its-servers-in-one-environment-variable#unit-tests.the-shipped-opencode-template-carries-the-worker-server-locked-down
}

// MARK: - Helpers

private extension AVariableRowGetsItsServersInOneEnvironmentVariableTests {
  static let id = DaemonStage.id(60)
  static let routing = ["COWORK_CONFIG": "/cowork/config.toml", "COWORK_RECORDS": "/cowork/records"]

  static let declared: [String: any ToolServerDescribing] = [
    "oyster": ToolServer(command: "/usr/bin/node", args: ["/opt/oyster"]),
  ]

  static func variableRow() -> CLI {
    var row = CLI(
      executable: "/bin/h",
      args: ["run", "{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    ).declaring(ToolServerRevision.served)
    row.mcpVariable = "HARNESS_CONFIG_CONTENT"
    row.mcpVariableFormat = .mcpLocalServersJSON
    row.mcpVariableBase =
      #"{"permissions": [{"action": "subagent", "resource": "*", "effect": "deny"}]}"#
    return row
  }

  static func object(_ text: String?) throws -> [String: Any] {
    let text = try #require(text)
    return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
  }

  /// The variable, naming this dispatch and the daemon's routing, and no
  /// server in argv.
  static func expectTheVariable(in spec: ProcessSpec) throws {
    #expect(!spec.arguments.contains { $0.contains("worker") || $0.contains("mcp") })
    let document = try object(spec.environment["HARNESS_CONFIG_CONTENT"])
    let mcp = try #require(document["mcp"] as? [String: Any])
    let servers = try #require(mcp["servers"] as? [String: [String: Any]])
    let environment = try #require(servers["worker"]?["environment"] as? [String: String])
    #expect(environment["COWORK_DISPATCH_ID"] == id.value)
    #expect(environment["COWORK_RECORDS"] == "/cowork/records")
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
    spawner: any ProcessSpawning,
  ) -> Launcher {
    Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: MemoryOutputStore(records: records as? MemoryRecordStore ?? MemoryRecordStore()),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      workerRouting: routing,
      files: MemoryLaunchFiles(),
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
