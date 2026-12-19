import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.an-undeclared-twice-named-or-unsupported-server-is-refused")
struct AnUndeclaredTwiceNamedOrUnsupportedServerIsRefusedTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.an-undeclared-twice-named-or-unsupported-server-is-refused#unit-tests.a-row-that-takes-no-servers-refuses-any-by-name
  @Test func `a row that takes no servers refuses any, by name`() {
    #expect(throws: ToolServerRefusal.rowTakesNoServers) {
      try resolve([.init(name: "oyster")], row: Self.bareRow())
    }
  }

  // @use-case:end workers.tool-servers.an-undeclared-twice-named-or-unsupported-server-is-refused#unit-tests.a-row-that-takes-no-servers-refuses-any-by-name

  // @use-case:workers.tool-servers.an-undeclared-twice-named-or-unsupported-server-is-refused#unit-tests.a-server-nobody-declared-is-refused-by-name-one-named-twice-is-refused
  @Test func `a server nobody declared is refused by name; one named twice is refused`() {
    #expect(throws: ToolServerRefusal.notDeclared("nobody")) {
      try resolve([.init(name: "nobody")], row: Self.flagRow())
    }
    #expect(throws: ToolServerRefusal.namedTwice("oyster")) {
      try resolve([.init(name: "oyster"), .init(name: "oyster")], row: Self.flagRow())
    }
  }
  // @use-case:end workers.tool-servers.an-undeclared-twice-named-or-unsupported-server-is-refused#unit-tests.a-server-nobody-declared-is-refused-by-name-one-named-twice-is-refused
}

// MARK: - Helpers

private extension AnUndeclaredTwiceNamedOrUnsupportedServerIsRefusedTests {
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
