import CoworkContract
import CoworkWorkers
import Testing
@testable import CoworkConfig

/// A checked document becomes values, and the rules the shape cannot see are
/// refused into the same list.
@Suite("config.loading.a-protected-variable-cannot-be-set-in-an-env-table")
struct AProtectedVariableCannotBeSetInAnEnvTableTests {
  let loader: any ConfigurationLoading = V1Loader()

  // @use-case:config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.protected-credential-destinations-refuse-the-load-for-rows-and-fronted-providers
  @Test(arguments: Array(ProtectedVariables.exact).sorted() + ["DYLD_ANYTHING", "LD_ANYTHING"])
  func `protected credential destinations refuse the load for rows and fronted providers`(
    name: String,
  ) {
    let own = Self.document(cli: Self.row(["credential": .string("env:\(name)")]))
    let fronted = Self.document(
      cli: Self.row(["providers": .array([.string("p")])]),
      more: ["provider": .table(["p": .table([
        "kind": .string("anthropic"), "base_url": .string("https://example.com"),
        "credential": .string("env:\(name)"),
      ])])],
    )
    for (document, path) in [(own, "cli.c.credential"), (fronted, "provider.p.credential")] {
      let refusals = loader.load(document).refusals
      #expect(refusals.count == 1)
      #expect(refusals.first?.path == path)
      #expect(refusals.first?.message.contains(name) == true)
    }
  }

  // @use-case:end config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.protected-credential-destinations-refuse-the-load-for-rows-and-fronted-providers

  // @use-case:config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.a-protected-variable-in-a-row-s-or-a-server-s-env-is-refused-by-name
  @Test(arguments: ["PATH", "HOME", "DYLD_INSERT_LIBRARIES", "LD_PRELOAD", "SHELL", "TMPDIR"])
  func `a protected variable in a row's or a server's env is refused by name`(name: String) {
    let row = Self.document(cli: Self.row(["env": .table([name: .string("x")])]))
    #expect(loader.load(row).refusals == [.protectedVariable(at: "cli.c.env.\(name)")])
    let server = Self.document(more: ["mcp": .table(["m": .table([
      "command": .string("/bin/m"), "env": .table([name: .string("x")]),
    ])])])
    #expect(loader.load(server).refusals == [.protectedVariable(at: "mcp.m.env.\(name)")])
  }

  // @use-case:end config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.a-protected-variable-in-a-row-s-or-a-server-s-env-is-refused-by-name

  // @use-case:config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.invalid-keys-refuse-at-load-and-at-both-worker-boundaries
  @Test(arguments: [
    "PATH=/tmp/evil",
    "HOME=/tmp/fake",
    "BASH_ENV=/tmp/evil.sh",
    "lowercase",
    "1NAME",
    "NAME=value",
    "HAS SPACE",
    "",
    "ÜPPER",
  ])
  func `invalid keys refuse at load and at both worker boundaries`(name: String) throws {
    let reader: any DocumentReading = TOMLDocumentReader()
    for table in ["cli.c.env", "mcp.m.env"] {
      let document = try reader.read("""
      schema = 1
      [cli.c]
      approval = "auto"
      executable = "/bin/c"
      args = ["{task}"]
      task_delivery = "argv"
      output = "raw"
      verdict = "exit_code"
      [mcp.m]
      command = "/bin/m"
      [\(table)]
      "\(name)" = "x"
      """)
      let refusals = loader.load(document).refusals
      #expect(refusals.count == 1)
      #expect(refusals.first?.path == "\(table).\(name)")
    }

    var cli = V1Loader.cli(from: Self.row())
    cli.environment = [name: "x"]
    let builder: any EnvironmentBuilding =
      EnvironmentBuilder(credentials: EnvironmentCredentials([:]))
    #expect(throws: EnvironmentRefusal.self) {
      try builder.build(for: cli, providers: [:], fronting: nil, values: TokenValues())
    }
    cli.mcpArgs = ["{mcp_config}"]
    let resolver: any ToolServerResolving = ToolServerResolver(coworkExecutable: "/bin/cowork")
    let declared: [String: any ToolServerDescribing] = [
      "m": ToolServer(command: "/bin/m", environment: [name: "x"]),
    ]
    #expect(throws: ToolServerRefusal.self) {
      try resolver.resolve(
        [ToolServerRequest(name: "m")],
        for: cli,
        declared: declared,
        values: TokenValues(),
        workspaceProvisioned: false,
      )
    }
  }

  // @use-case:end config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.invalid-keys-refuse-at-load-and-at-both-worker-boundaries

  // @use-case:config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.an-ordinary-variable-is-not-protected
  @Test(arguments: [
    "OYSTER_AGENT",
    "GROK_CLAUDE_MCPS_ENABLED",
    "PATHS",
    "HOMEBREW_PREFIX",
    "MY_LD",
    "_",
    "NAME_123",
  ])
  func `an ordinary variable is not protected`(name: String) {
    let row = Self.document(cli: Self.row(["env": .table([name: .string("x")])]))
    #expect(loader.load(row).refusals.isEmpty)
  }
  // @use-case:end config.loading.a-protected-variable-cannot-be-set-in-an-env-table#unit-tests.an-ordinary-variable-is-not-protected
}

// MARK: - Helpers

private extension AProtectedVariableCannotBeSetInAnEnvTableTests {
  /// A row with the five required keys and nothing else.
  static func row(_ extra: [String: ConfigValue] = [:]) -> [String: ConfigValue] {
    var row: [String: ConfigValue] = [
      "executable": .string("/bin/c"),
      "args": .array([.string("{task}")]),
      "task_delivery": .string("argv"),
      "approval": .string("auto"),
      "output": .string("raw"),
      "verdict": .string("exit_code"),
    ]
    for (key, value) in extra {
      row[key] = value
    }
    return row
  }

  static func document(cli: [String: ConfigValue] = row(), more: [String: ConfigValue] = [:])
    -> [String: ConfigValue]
  {
    var document: [String: ConfigValue] = ["schema": .integer(1), "cli": .table(["c": .table(cli)])]
    for (key, value) in more {
      document[key] = value
    }
    return document
  }

  static let fullRow: [String: ConfigValue] = row([
    "model_args": .array([.string("-m"), .string("{model}")]),
    "effort_args": .array([.string("--effort={effort}")]),
    "workspace_args": .array([.string("-C"), .string("{workspace}")]),
    "resume_args": .array([.string("--resume"), .string("{resume}")]),
    "continuation_field": .string("session_id"),
    "credential": .string("env:C_KEY"),
    "providers": .array([.string("p")]),
    "timeout_seconds": .integer(30),
    "workers": .string("detached"),
    "standing_file": .string("{workspace}/.s.md"),
    "standing_args": .array([.string("--sys"), .string("{standing_file}")]),
    "mcp_file": .string(".c/servers.json"),
    "mcp_file_format": .string("mcp_servers_json"),
    "env": .table(["C_QUIET": .string("1")]),
    "models": .table(["source": .string("command_output"), "args": .array([.string("models")])]),
    "isolate": .table(["var": .string("C_HOME"), "seed": .string("~/.c/auth")]),
    "session": .table([
      "protocol": .string("mcp"), "args": .array([.string("serve")]), "turn_seconds": .integer(5),
    ]),
  ])

  static let fullDocument = document(cli: fullRow, more: ["provider": .table(["p": .table([
    "kind": .string("anthropic"), "base_url": .string("https://api.example.com"),
    "credential": .string("env:P_KEY"),
  ])])])
}
