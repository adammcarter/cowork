import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names")
struct ADispatchsOverrideAppliesExceptToProtectedNamesTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.override-keys-must-be-bare-ascii-upper-snake-identifiers
  @Test(arguments: [
    "\"DYLD_INSERT_LIBRARIES\"",
    "\"PATH\"",
    "A.B",
    "A B",
    "A-B",
    "1A",
    "",
    "lower",
    "ÅBC",
    "A\nB",
    "A=B",
  ])
  func `override keys must be bare ASCII upper snake identifiers`(name: String) {
    for row in [Self.flagRow(), Self.fileRow(.mcpServersJSON), Self.fileRow(.mcpServersTOML)] {
      let fault = #expect(throws: ToolServerRefusal.self) {
        try resolve([.init(name: "oracle", environment: [name: "x"])], row: row, provisioned: true)
      }
      #expect(String(describing: fault).contains("oracle"))
      #expect(String(describing: fault).contains(String(reflecting: name)))
    }
  }

  // @use-case:end workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.override-keys-must-be-bare-ascii-upper-snake-identifiers

  // @use-case:workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.bare-identifier-boundaries-are-accepted
  @Test(arguments: ["A", "_", "_A1", "UPPER_SNAKE_2"])
  func `bare identifier boundaries are accepted`(name: String) throws {
    let handover = try resolve(
      [.init(name: "oracle", environment: [name: "1"])],
      row: Self.flagRow(),
    )
    #expect(handover.servers[1].environment[name] == "1")
  }

  // @use-case:end workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.bare-identifier-boundaries-are-accepted

  // @use-case:workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.a-dispatch-s-override-replaces-or-adds-an-env-entry-filled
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

  // @use-case:end workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.a-dispatch-s-override-replaces-or-adds-an-env-entry-filled

  // @use-case:workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.an-override-of-a-protected-variable-is-refused-by-server-and-name
  @Test(arguments: ["PATH", "HOME", "DYLD_INSERT_LIBRARIES", "LD_PRELOAD"])
  func `an override of a protected variable is refused by server and name`(variable: String) {
    #expect(throws: ToolServerRefusal.protectedOverride(server: "oracle", variable: variable)) {
      try resolve([.init(name: "oracle", environment: [variable: "x"])], row: Self.flagRow())
    }
  }
  // @use-case:end workers.tool-servers.a-dispatchs-override-applies-except-to-protected-names#unit-tests.an-override-of-a-protected-variable-is-refused-by-server-and-name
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
