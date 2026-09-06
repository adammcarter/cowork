import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
struct ToolServerResolverTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  @Test func `naming no servers hands over nothing, not even the built-in one`() throws {
    let handover = try resolve([], row: Self.flagRow())
    #expect(handover == .none)
  }

  @Test func `a row that takes no servers refuses any, by name`() {
    #expect(throws: ToolServerRefusal.rowTakesNoServers) {
      try resolve([.init(name: "oracle")], row: Self.bareRow())
    }
  }

  @Test func `a server nobody declared is refused by name; one named twice is refused`() {
    #expect(throws: ToolServerRefusal.notDeclared("nobody")) {
      try resolve([.init(name: "nobody")], row: Self.flagRow())
    }
    #expect(throws: ToolServerRefusal.namedTwice("oracle")) {
      try resolve([.init(name: "oracle"), .init(name: "oracle")], row: Self.flagRow())
    }
  }

  @Test func `the built-in worker server comes first, as this cowork in worker mode`() throws {
    let handover = try resolve([.init(name: "xcode")], row: Self.flagRow())
    #expect(handover.servers.map(\.name) == ["worker", "xcode"])
    #expect(handover.servers[0].command == "/opt/cowork")
    #expect(handover.servers[0].args == ["worker"])
  }

  @Test func `naming worker yourself is refused as named twice`() {
    #expect(throws: ToolServerRefusal.namedTwice("worker")) {
      try resolve([.init(name: "worker")], row: Self.flagRow())
    }
  }

  @Test func `tokens are filled in a server's args and env values, never its command`() throws {
    let handover = try resolve(
      [.init(name: "oracle")],
      row: Self.flagRow(),
      values: TokenValues([.model: "opus"]),
    )
    let oracle = handover.servers[1]
    #expect(oracle.command == "/usr/bin/node")
    #expect(oracle.args == ["/opt/oracle", "--agent", "opus"])
    #expect(oracle.environment == ["ORACLE_AGENT": "opus", "ORACLE_SCOPE": "default"])
  }

  @Test func `a dispatch's override replaces or adds an env entry, filled`() throws {
    let request = ToolServerRequest(
      name: "oracle",
      environment: ["ORACLE_ROOT_DIR": "/repo", "ORACLE_SCOPE": "{model}"],
    )
    let handover = try resolve([request], row: Self.flagRow(), values: TokenValues([.model: "m"]))
    #expect(handover.servers[1].environment == [
      "ORACLE_AGENT": "m",
      "ORACLE_SCOPE": "m",
      "ORACLE_ROOT_DIR": "/repo",
    ])
  }

  @Test(arguments: ["PATH", "HOME", "DYLD_INSERT_LIBRARIES", "LD_PRELOAD"])
  func `an override of a protected variable is refused by server and name`(variable: String) {
    #expect(throws: ToolServerRefusal.protectedOverride(server: "oracle", variable: variable)) {
      try resolve([.init(name: "oracle", environment: [variable: "x"])], row: Self.flagRow())
    }
  }

  // MARK: By flag

  @Test func `a flag row gets mcp_args once, mcp_server_args per server, mcp_env_args per entry`(
  ) throws {
    let handover = try resolve(
      [.init(name: "oracle")],
      row: Self.flagRow(),
      values: TokenValues([.model: "m"]),
    )
    #expect(handover.file == nil)
    #expect(handover.arguments == [
      "--mcp-config", "{mcp_config}",
      "--allowed-tools", "mcp__worker",
      "--allowed-tools", "mcp__oracle",
      "--env", "mcp__oracle", "ORACLE_AGENT=\"m\"",
      "--env", "mcp__oracle", "ORACLE_SCOPE=\"default\"",
    ])
  }

  @Test func `codex's shape: command and args as TOML inside -c flags`() throws {
    var row = Self.bareRow()
    row.mcpServerArgs = [
      "-c",
      "mcp_servers.{mcp_name}.command={mcp_command}",
      "-c",
      "mcp_servers.{mcp_name}.args={mcp_arguments}",
    ]
    row.mcpEnvArgs = ["-c", "mcp_servers.{mcp_name}.env.{mcp_env_key}={mcp_env_value}"]
    let handover = try resolve([.init(name: "xcode")], row: row)
    #expect(handover.arguments == [
      "-c", "mcp_servers.worker.command=\"/opt/cowork\"",
      "-c", "mcp_servers.worker.args=[\"worker\"]",
      "-c", "mcp_servers.xcode.command=\"/usr/local/bin/xcode-bridge\"",
      "-c", "mcp_servers.xcode.args=[]",
    ])
  }

  // MARK: By file

  @Test func `a file row gets no arguments and a file to write into the workspace`() throws {
    let handover = try resolve(
      [.init(name: "xcode")],
      row: Self.fileRow(.mcpServersJSON),
      provisioned: true,
    )
    #expect(handover.arguments.isEmpty)
    let file = try #require(handover.file)
    #expect(file.relativePath == ".cursor/mcp.json")
    let object = try JSONSerialization.jsonObject(with: Data(file.contents.utf8)) as? [String: Any]
    let servers = object?["mcpServers"] as? [String: Any]
    #expect(Set(servers?.keys ?? [:].keys) == ["worker", "xcode"])
    let worker = servers?["worker"] as? [String: Any]
    #expect(worker?["command"] as? String == "/opt/cowork")
    #expect(worker?["args"] as? [String] == ["worker"])
  }

  @Test func `a file row without a provisioned workspace is refused, naming the file`() {
    #expect(throws: ToolServerRefusal.fileNeedsAProvisionedWorkspace(file: ".cursor/mcp.json")) {
      try resolve([.init(name: "xcode")], row: Self.fileRow(.mcpServersJSON), provisioned: false)
    }
  }

  @Test func `a file row naming nothing needs no workspace and gets nothing`() throws {
    #expect(try resolve([], row: Self.fileRow(.mcpServersJSON), provisioned: false) == .none)
  }

  @Test func `the TOML shape is one table per server with enabled and an env table`() throws {
    let handover = try resolve(
      [.init(name: "oracle")],
      row: Self.fileRow(.mcpServersTOML),
      provisioned: true,
      values: TokenValues([.model: "m"]),
    )
    let file = try #require(handover.file)
    #expect(file.contents == """
    [mcp_servers.worker]
    command = "/opt/cowork"
    args = ["worker"]
    enabled = true

    [mcp_servers.oracle]
    command = "/usr/bin/node"
    args = ["/opt/oracle", "--agent", "m"]
    enabled = true

    [mcp_servers.oracle.env]
    ORACLE_AGENT = "m"
    ORACLE_SCOPE = "default"

    """)
  }

  @Test(arguments: Hostile.strings)
  func `a hostile value survives both file shapes as itself`(value: String) throws {
    let request = ToolServerRequest(name: "oracle", environment: ["V": value])
    let toml = try #require(try resolve(
      [request],
      row: Self.fileRow(.mcpServersTOML),
      provisioned: true,
    ).file)
    #expect(toml.contents.contains("V = \(ToolServerDocument.tomlString(value))"))
    let json = try #require(try resolve(
      [request],
      row: Self.fileRow(.mcpServersJSON),
      provisioned: true,
    ).file)
    let object = try JSONSerialization.jsonObject(with: Data(json.contents.utf8)) as? [String: Any]
    let env =
      ((object?["mcpServers"] as? [
        String: Any
      ])?["oracle"] as? [String: Any])?["env"] as? [String: String]
    #expect(env?["V"] == value)
  }

  @Test(arguments: [
    "plain",
    "with \"quotes\"",
    "back\\slash",
    "line\nbreak",
    "tab\there",
    "\u{1}ctrl",
    "λ🙂",
  ])
  func `a TOML string round-trips through the reader`(text: String) throws {
    let document = try TOMLDocumentReader().read("x = \(ToolServerDocument.tomlString(text))")
    #expect(document["x"] == .string(text))
  }
}

// MARK: - Helpers

private extension ToolServerResolverTests {
  static let declared: [String: any ToolServerDescribing] = [
    "oracle": ToolServer(
      command: "/usr/bin/node", args: ["/opt/oracle", "--agent", "{model}"],
      environment: ["ORACLE_AGENT": "{model}", "ORACLE_SCOPE": "default"],
    ),
    "xcode": ToolServer(command: "/usr/local/bin/xcode-bridge"),
  ]

  static func bareRow() -> CLI {
    CLI(
      executable: "/bin/c",
      args: ["{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
  }

  static func flagRow() -> CLI {
    var row = bareRow()
    row.mcpArgs = ["--mcp-config", "{mcp_config}"]
    row.mcpServerArgs = ["--allowed-tools", "mcp__{mcp_name}"]
    row.mcpEnvArgs = ["--env", "mcp__{mcp_name}", "{mcp_env_key}={mcp_env_value}"]
    return row
  }

  static func fileRow(_ format: ToolServerFileFormat) -> CLI {
    var row = bareRow()
    row.mcpFile = format == .mcpServersJSON ? ".cursor/mcp.json" : ".grok/config.toml"
    row.mcpFileFormat = format
    return row
  }

  func resolve(
    _ requests: [ToolServerRequest], row: CLI, provisioned: Bool = false,
    values: TokenValues = TokenValues(),
  ) throws(ToolServerRefusal) -> ToolServerHandover {
    try resolver.resolve(
      requests, for: row, declared: Self.declared, values: values,
      workspaceProvisioned: provisioned,
    )
  }
}
