//: @use-case:workers.tool_servers.a_flag_row_gets_flags_per_server_and_per_entry
import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool_servers.a_flag_row_gets_flags_per_server_and_per_entry")
struct AFlagRowGetsFlagsPerServerAndPerEntryTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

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
}

// MARK: - Helpers

private extension AFlagRowGetsFlagsPerServerAndPerEntryTests {
  static let declared: [String: any ToolServerDescribing] = [
    "oracle": ToolServer(
      command: "/usr/bin/node",
      args: ["/opt/oracle", "--agent", "{model}"],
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

//: @use-case:end workers.tool_servers.a_flag_row_gets_flags_per_server_and_per_entry
