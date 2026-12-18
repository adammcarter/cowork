import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The servers a dispatch names become what the worker gets: by flag or by
/// file, the built-in worker server first, overrides applied except protected.
@Suite("workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry")
struct AFlagRowGetsFlagsPerServerAndPerEntryTests {
  let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/opt/cowork")

  // @use-case:workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry#unit-tests.a-flag-row-gets-mcp-args-once-mcp-server-args-per-server-mcp-env-args-per-entry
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

  // @use-case:end workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry#unit-tests.a-flag-row-gets-mcp-args-once-mcp-server-args-per-server-mcp-env-args-per-entry

  // @use-case:workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry#unit-tests.codex-s-shape-command-and-args-as-toml-inside-c-flags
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

  // @use-case:end workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry#unit-tests.codex-s-shape-command-and-args-as-toml-inside-c-flags

  // @use-case:workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry#unit-tests.the-shipped-codex-template-requires-selected-servers-on-fresh-and-resumed-launches
  @Test(arguments: [[], ["xcode"], ["xcode", "oracle"]], [false, true])
  func `the shipped codex template requires selected servers on fresh and resumed launches`(
    names: [String],
    resumed: Bool,
  ) async throws {
    let row = try Self.codexTemplate()
    let stage = LaunchStage(row: row, servers: Self.declared)
    let request = stage.request(toolServers: names.map { ToolServerRequest(name: $0) }).updating {
      $0.invocation = $0.invocation.updating {
        $0.resume = resumed ? "thread-id" : nil
      }
    }

    let run = try await stage.launch(request)
    _ = try await run.settled()
    let spec = try #require(await stage.spawner.specs.first)
    let tail = resumed ? ["resume", "thread-id", "-"] : []
    #expect(Array(spec.arguments.suffix(tail.count)) == tail)
    let options = Array(spec.arguments.dropLast(tail.count))
    let settings = options.enumerated().compactMap { index, argument in
      index > 0 && options[index - 1] == "-c" ? argument : nil
    }
    let servers = names.isEmpty ? [] : ["worker"] + names
    #expect(settings.filter { $0.contains(".required=") }
      == servers.map { "mcp_servers.\($0).required=true" })
    if names.isEmpty {
      #expect(!options.contains { $0.hasPrefix("mcp_servers.") })
    }
  }
  // @use-case:end workers.tool-servers.a-flag-row-gets-flags-per-server-and-per-entry#unit-tests.the-shipped-codex-template-requires-selected-servers-on-fresh-and-resumed-launches
}

// MARK: - Helpers

private extension AFlagRowGetsFlagsPerServerAndPerEntryTests {
  static func codexTemplate() throws -> CLI {
    let url = PackageRoot.url.appending(path: "templates/codex.toml.template")
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = try TOMLDocumentReader().read("schema = 1\n" + text)
    let outcome = CompatibleLoader().load(document)
    let configuration = try #require(outcome.configuration)
    var row = try #require(configuration.clis["codex"] as? CLI)
    row.isolation = nil
    return row
  }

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
