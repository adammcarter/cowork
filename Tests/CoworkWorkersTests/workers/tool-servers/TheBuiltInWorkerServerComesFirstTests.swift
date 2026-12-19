import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.the-built-in-worker-server-comes-first")
struct TheBuiltInWorkerServerComesFirstTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.the-built-in-worker-server-comes-first#unit-tests.the-built-in-worker-server-comes-first-as-this-cowork-in-worker-mode
  @Test func `the built-in worker server comes first, as this cowork in worker mode`() throws {
    let handover = try resolve([.init(name: "xcode")], row: Self.flagRow())
    #expect(handover.servers.map(\.name) == ["worker", "xcode"])
    #expect(handover.servers[0].command == "/opt/cowork")
    #expect(handover.servers[0].args == ["worker"])
  }

  // @use-case:end workers.tool-servers.the-built-in-worker-server-comes-first#unit-tests.the-built-in-worker-server-comes-first-as-this-cowork-in-worker-mode

  // @use-case:workers.tool-servers.the-built-in-worker-server-comes-first#unit-tests.naming-worker-yourself-is-refused-as-named-twice
  @Test func `naming worker yourself is refused as named twice`() {
    #expect(throws: ToolServerRefusal.namedTwice("worker")) {
      try resolve([.init(name: "worker")], row: Self.flagRow())
    }
  }
  // @use-case:end workers.tool-servers.the-built-in-worker-server-comes-first#unit-tests.naming-worker-yourself-is-refused-as-named-twice
}

// MARK: - Helpers

private extension TheBuiltInWorkerServerComesFirstTests {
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
