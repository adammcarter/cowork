//: @use-case:workers.tool_servers.a_dispatchs_override_applies_except_to_protected_names
import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool_servers.a_dispatchs_override_applies_except_to_protected_names")
struct ADispatchsOverrideAppliesExceptToProtectedNamesTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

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
}

// MARK: - Helpers

private extension ADispatchsOverrideAppliesExceptToProtectedNamesTests {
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

//: @use-case:end workers.tool_servers.a_dispatchs_override_applies_except_to_protected_names
