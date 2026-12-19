import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.tokens-fill-args-and-env-but-never-the-command")
struct TokensFillArgsAndEnvButNeverTheCommandTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.tokens-fill-args-and-env-but-never-the-command#unit-tests.final-launch-flags-preserve-the-resolver-output-and-only-fill-the-config-path
  @Test(arguments: [false, true])
  func `final launch flags preserve the resolver output and only fill the config path`(
    configFlag: Bool,
  ) async throws {
    var row = Self.bareRow()
    row.modelArgs = ["--model", "{model}"]
    row.mcpServerArgs = [
      "-c",
      "mcp_servers.{mcp_name}.command={mcp_command}",
      "-c",
      "mcp_servers.{mcp_name}.args={mcp_arguments}",
    ]
    row.mcpEnvArgs = ["-c", "mcp_servers.{mcp_name}.env.{mcp_env_key}={mcp_env_value}"]
    if configFlag {
      row.mcpArgs = ["--config", "{mcp_config}"]
    }
    let declaration = ToolServer(
      command: "{model}",
      args: ["{workspace}", "{model}"],
      environment: ["VALUE": "{workspace}"],
    )
    let stage = LaunchStage(row: row, servers: ["oyster": declaration])
    let values = TokenValues([.model: "/tmp/payload", .workspace: "{model}"])
    let requests = [ToolServerRequest(name: "oyster")]
    let handover = try resolver.resolve(
      requests,
      for: row,
      declared: ["oyster": declaration],
      values: values,
      workspaceProvisioned: false,
    )
    let run = try await stage.launch(stage.request(
      model: "/tmp/payload",
      workspace: "{model}",
      toolServers: requests,
    ))
    _ = try await run.settled()
    let spec = try #require(await stage.spawner.specs.first)
    let expected = Substitution().fill(handover.arguments, with: TokenValues([
      .mcpConfig: stage.files.toolServerConfigPath(for: stage.id),
    ]))
    #expect(Array(spec.arguments.suffix(expected.count)) == expected)
    #expect(spec.arguments.contains("mcp_servers.oyster.command=\"{model}\""))
    #expect(spec.arguments.contains("mcp_servers.oyster.env.VALUE=\"{model}\""))
  }

  // @use-case:end workers.tool-servers.tokens-fill-args-and-env-but-never-the-command#unit-tests.final-launch-flags-preserve-the-resolver-output-and-only-fill-the-config-path

  // @use-case:workers.tool-servers.tokens-fill-args-and-env-but-never-the-command#unit-tests.tokens-are-filled-in-a-server-s-args-and-env-values-never-its-command
  @Test func `tokens are filled in a server's args and env values, never its command`() throws {
    let handover = try resolve(
      [.init(name: "oyster")],
      row: Self.flagRow(),
      values: TokenValues([.model: "opus"]),
    )
    let oyster = handover.servers[1]
    #expect(oyster.command == "/usr/bin/node")
    #expect(oyster.args == ["/opt/oyster", "--agent", "opus"])
    #expect(oyster.environment == ["OYSTER_AGENT": "opus", "OYSTER_SCOPE": "default"])
  }
  // @use-case:end workers.tool-servers.tokens-fill-args-and-env-but-never-the-command#unit-tests.tokens-are-filled-in-a-server-s-args-and-env-values-never-its-command
}

// MARK: - Helpers

private extension TokensFillArgsAndEnvButNeverTheCommandTests {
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
