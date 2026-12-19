import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace")
struct AFileRowGetsAFileInItsProvisionedWorkspaceTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.toml-keys-retain-their-exact-spelling-and-position
  @Test(arguments: ["\"PATH\"", "A.B", "x]", "line\nbreak", "λ🙂"])
  func `TOML keys retain their exact spelling and position`(name: String) throws {
    let rendered = ToolServerDocument.render([
      ResolvedToolServer(name: name, command: "tool", environment: [name: "value"]),
    ], as: .mcpServersTOML)
    let document = try TOMLDocumentReader().read(rendered)
    let servers = try #require(document["mcp_servers"]?.table)
    #expect(Set(servers.keys) == [name])
    #expect(servers[name]?.table?["env"]?.table == [name: .string("value")])
  }

  // @use-case:end workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.toml-keys-retain-their-exact-spelling-and-position

  // @use-case:workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-file-row-gets-no-arguments-and-a-file-to-write-into-the-workspace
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

  // @use-case:end workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-file-row-gets-no-arguments-and-a-file-to-write-into-the-workspace

  // @use-case:workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-file-row-without-a-provisioned-workspace-is-refused-naming-the-file
  @Test func `a file row without a provisioned workspace is refused, naming the file`() {
    #expect(throws: ToolServerRefusal.fileNeedsAProvisionedWorkspace(file: ".cursor/mcp.json")) {
      try resolve([.init(name: "xcode")], row: Self.fileRow(.mcpServersJSON), provisioned: false)
    }
  }

  // @use-case:end workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-file-row-without-a-provisioned-workspace-is-refused-naming-the-file

  // @use-case:workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.the-toml-shape-is-one-table-per-server-with-enabled-and-an-env-table
  @Test func `the TOML shape is one table per server with enabled and an env table`() throws {
    let handover = try resolve(
      [.init(name: "oyster")],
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

    [mcp_servers.oyster]
    command = "/usr/bin/node"
    args = ["/opt/oyster", "--agent", "m"]
    enabled = true

    [mcp_servers.oyster.env]
    OYSTER_AGENT = "m"
    OYSTER_SCOPE = "default"

    """)
  }

  // @use-case:end workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.the-toml-shape-is-one-table-per-server-with-enabled-and-an-env-table

  // @use-case:workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-hostile-value-survives-both-file-shapes-as-itself
  @Test(arguments: Hostile.strings)
  func `a hostile value survives both file shapes as itself`(value: String) throws {
    let request = ToolServerRequest(name: "oyster", environment: ["V": value])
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
      ])?["oyster"] as? [String: Any])?["env"] as? [String: String]
    #expect(env?["V"] == value)
  }

  // @use-case:end workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-hostile-value-survives-both-file-shapes-as-itself

  // @use-case:workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-toml-string-round-trips-through-the-reader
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
  // @use-case:end workers.tool-servers.a-file-row-gets-a-file-in-its-provisioned-workspace#unit-tests.a-toml-string-round-trips-through-the-reader
}

// MARK: - Helpers

private extension AFileRowGetsAFileInItsProvisionedWorkspaceTests {
  static let declared: [String: any ToolServerDescribing] = [
    "oyster": ToolServer(
      command: "/usr/bin/node",
      args: ["/opt/oyster", "--agent", "{model}"],
      environment: ["OYSTER_AGENT": "{model}", "OYSTER_SCOPE": "default"],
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
    ).declaring(ToolServerRevision.served)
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
    _ requests: [ToolServerRequest],
    row: CLI,
    provisioned: Bool = false,
    values: TokenValues = TokenValues(),
  ) throws(ToolServerRefusal) -> ToolServerHandover {
    try resolver.resolve(
      requests,
      for: row,
      declared: Self.declared,
      values: values,
      workspaceProvisioned: provisioned,
    )
  }
}
