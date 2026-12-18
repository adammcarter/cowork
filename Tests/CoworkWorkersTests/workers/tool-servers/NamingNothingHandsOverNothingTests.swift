import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.naming-nothing-hands-over-nothing")
struct NamingNothingHandsOverNothingTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.naming-nothing-hands-over-nothing#unit-tests.naming-no-servers-hands-over-nothing-not-even-the-built-in-one
  @Test func `naming no servers hands over nothing, not even the built-in one`() throws {
    let handover = try resolve([], row: Self.flagRow())
    #expect(handover == .none)
  }

  // @use-case:end workers.tool-servers.naming-nothing-hands-over-nothing#unit-tests.naming-no-servers-hands-over-nothing-not-even-the-built-in-one

  // @use-case:workers.tool-servers.naming-nothing-hands-over-nothing#unit-tests.a-file-row-naming-nothing-needs-no-workspace-and-gets-nothing
  @Test func `a file row naming nothing needs no workspace and gets nothing`() throws {
    #expect(try resolve([], row: Self.fileRow(.mcpServersJSON), provisioned: false) == .none)
  }
  // @use-case:end workers.tool-servers.naming-nothing-hands-over-nothing#unit-tests.a-file-row-naming-nothing-needs-no-workspace-and-gets-nothing
}

// MARK: - Helpers

private extension NamingNothingHandsOverNothingTests {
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
