import Testing
@testable import CoworkConfig

/// A checked document becomes values, and the rules the shape cannot see are
/// refused into the same list.
struct V1LoaderTests {
  let loader: any ConfigurationLoading = V1Loader()

  // MARK: Values

  @Test func `a minimal row loads with its five values and nothing invented`() throws {
    let configuration = try #require(loader.load(Self.document()).configuration)
    let cli = try #require(configuration.clis["c"])
    #expect(cli.executable == "/bin/c")
    #expect(cli.args == ["{task}"])
    #expect(cli.taskDelivery == .argv)
    #expect(cli.output == .raw)
    #expect(cli.verdict == .exitCode)
    #expect(cli.modelArgs == nil)
    #expect(cli.timeoutSeconds == nil)
    #expect(cli.providers.isEmpty)
    #expect(cli.environment.isEmpty)
    #expect(cli.models == nil)
    #expect(cli.session == nil)
    #expect(configuration.general.attachment == .attached, "the default")
    #expect(configuration.schemaVersion == 1)
  }

  @Test func `every cli key lands in its value`() throws {
    let outcome = loader.load(Self.fullDocument)
    let loaded = try #require(outcome.configuration?.clis["c"], "\(outcome.refusals)")
    #expect(loaded.modelArgs == ["-m", "{model}"])
    #expect(loaded.effortArgs == ["--effort={effort}"])
    #expect(loaded.workspaceArgs == ["-C", "{workspace}"])
    #expect(loaded.resumeArgs == ["--resume", "{resume}"])
    #expect(loaded.continuationField == "session_id")
    #expect(loaded.credential == CredentialReference(variable: "C_KEY"))
    #expect(loaded.providers == ["p"])
    #expect(loaded.timeoutSeconds == 30)
    #expect(loaded.attachment == .detached)
    #expect(loaded.standingFile == "{workspace}/.s.md")
    #expect(loaded.standingArgs == ["--sys", "{standing_file}"])
    #expect(loaded.mcpFile == ".c/servers.json")
    #expect(loaded.mcpFileFormat == .mcpServersJSON)
    #expect(loaded.environment == ["C_QUIET": "1"])
  }

  @Test func `a row's subtables and a provider land in their values`() throws {
    let configuration = try #require(loader.load(Self.fullDocument).configuration)
    let loaded = try #require(configuration.clis["c"])
    #expect(loaded.models?.source == .commandOutput)
    #expect(loaded.models?.args == ["models"])
    #expect(loaded.isolation?.variable == "C_HOME")
    #expect(loaded.isolation?.seed == "~/.c/auth")
    #expect(loaded.session?.protocolName == .mcp)
    #expect(loaded.session?.args == ["serve"])
    #expect(loaded.session?.turnSeconds == 5)
    #expect(loaded.session?.totalSeconds == nil)
    let endpoint = try #require(configuration.providers["p"])
    #expect(endpoint.kind == .anthropic)
    #expect(endpoint.baseURL == "https://api.example.com")
    #expect(endpoint.credential == CredentialReference(variable: "P_KEY"))
    #expect(endpoint.chatPath == nil)
  }

  @Test func `general, servers, profiles, retention and roles load`() throws {
    let document = Self.document(more: [
      "general": .table(["workers": .table(["attachment": .string("detached")])]),
      "mcp": .table(["m": .table([
        "command": .string("/usr/bin/node"), "args": .array([.string("m.js")]),
        "env": .table(["M_A": .string("1")]),
      ])]),
      "profile": .table(["small": .table([
        "cli": .array([.string("c")]), "cli_models": .table(["c": .array([.string("s1")])]),
      ])]),
      "retention": .table(["sealed_bytes_total": .integer(4096)]),
      "roles": .table(["projects": .array([.string("/p")])]),
    ])
    let configuration = try #require(loader.load(document).configuration)
    #expect(configuration.general.attachment == .detached)
    #expect(configuration.servers["m"]?.command == "/usr/bin/node")
    #expect(configuration.servers["m"]?.args == ["m.js"])
    #expect(configuration.servers["m"]?.environment == ["M_A": "1"])
    #expect(configuration.profiles["small"]?.clis == ["c"])
    #expect(configuration.profiles["small"]?.cliModels == ["c": ["s1"]])
    #expect(configuration.retention.sealedBytesTotal == 4096)
    #expect(configuration.retention.liveBytesTotal == nil)
    #expect(configuration.roleProjects == ["/p"])
  }

  // MARK: The rules only a loader can see

  @Test func `a shape fault is refused before any rule below is judged`() {
    var document = Self.document(cli: Self.row(["args": .array([.string("x")])]))
    document["nowhere"] = .table([:])
    #expect(loader.load(document).refusals == [.unknownTable("nowhere")])
  }

  @Test(arguments: [
    ["-p", "{task}"], ["{task}"], ["--prefix={task}", "{task}"],
  ])
  func `argv delivery accepts args holding {task} as a whole element`(args: [String]) {
    let document = Self.document(cli: Self.row(["args": .array(args.map(ConfigValue.string))]))
    #expect(loader.load(document).refusals.isEmpty)
  }

  @Test(arguments: [[String](), ["-p"], ["--task={task}"], ["{ task }"], ["{TASK}"]])
  func `argv delivery refuses args without {task} as a whole element`(args: [String]) {
    let document = Self.document(cli: Self.row(["args": .array(args.map(ConfigValue.string))]))
    #expect(loader.load(document).refusals == [.taskNotAWholeArgument(at: "cli.c.args")])
  }

  @Test func `stdin delivery does not need {task} in args`() {
    let document = Self.document(cli: Self.row([
      "args": .array([.string("-p")]), "task_delivery": .string("stdin_raw"),
    ]))
    #expect(loader.load(document).refusals.isEmpty)
  }

  @Test(arguments: [
    ("model_args", "{model}"), ("effort_args", "{effort}"), ("workspace_args", "{workspace}"),
    ("mcp_args", "{mcp_config}"),
  ])
  func `a list that must carry a token is refused without it, and accepted with it inside a word`(
    key: String, token: String,
  ) {
    let without = Self.document(cli: Self.row([key: .array([.string("--flag")])]))
    #expect(loader.load(without).refusals == [.tokenMissing(at: "cli.c.\(key)", token: token)])
    let within = Self.document(cli: Self.row([key: .array([.string("--flag=\(token)")])]))
    #expect(loader.load(within).refusals.isEmpty)
  }

  @Test func `resume_args needs continuation_field, and says so once`() {
    let document = Self.document(cli: Self.row(["resume_args": .array([.string("{resume}")])]))
    #expect(loader.load(document).refusals == [.requires(
      at: "cli.c.resume_args",
      other: "continuation_field",
    )])
  }

  @Test func `standing_args needs standing_file`() {
    let document = Self
      .document(cli: Self.row(["standing_args": .array([.string("{standing_file}")])]))
    #expect(loader.load(document).refusals == [.requires(
      at: "cli.c.standing_args",
      other: "standing_file",
    )])
  }

  @Test func `mcp_file needs mcp_file_format and cannot sit beside mcp_args`() {
    let alone = Self.document(cli: Self.row(["mcp_file": .string(".c/s.json")]))
    #expect(loader.load(alone).refusals == [.requires(
      at: "cli.c.mcp_file",
      other: "mcp_file_format",
    )])
    let both = Self.document(cli: Self.row([
      "mcp_file": .string(".c/s.json"), "mcp_file_format": .string("mcp_servers_json"),
      "mcp_args": .array([.string("{mcp_config}")]),
    ]))
    #expect(loader.load(both).refusals == [.conflicts(at: "cli.c.mcp_file", with: "mcp_args")])
  }

  @Test(arguments: [0, -1, -600])
  func `a timeout that is not positive is refused with the number`(seconds: Int) {
    let document = Self.document(cli: Self.row(["timeout_seconds": .integer(seconds)]))
    #expect(loader.load(document).refusals == [.notPositive(
      at: "cli.c.timeout_seconds",
      found: seconds,
    )])
  }

  @Test(arguments: ["turn_seconds", "input_wait_seconds", "total_seconds"])
  func `a session bound that is not positive is refused`(key: String) {
    let document = Self.document(cli: Self.row(["session": .table([
      "protocol": .string("mcp"), "args": .array([]), key: .integer(0),
    ])]))
    #expect(loader.load(document).refusals == [.notPositive(at: "cli.c.session.\(key)", found: 0)])
  }

  @Test(arguments: ["PATH", "HOME", "DYLD_INSERT_LIBRARIES", "LD_PRELOAD", "SHELL", "TMPDIR"])
  func `a protected variable in a row's or a server's env is refused by name`(name: String) {
    let row = Self.document(cli: Self.row(["env": .table([name: .string("x")])]))
    #expect(loader.load(row).refusals == [.protectedVariable(at: "cli.c.env.\(name)")])
    let server = Self.document(more: ["mcp": .table(["m": .table([
      "command": .string("/bin/m"), "env": .table([name: .string("x")]),
    ])])])
    #expect(loader.load(server).refusals == [.protectedVariable(at: "mcp.m.env.\(name)")])
  }

  @Test(arguments: [
    "ORACLE_AGENT",
    "GROK_CLAUDE_MCPS_ENABLED",
    "PATHS",
    "HOMEBREW_PREFIX",
    "MY_LD"
  ])
  func `an ordinary variable is not protected`(name: String) {
    let row = Self.document(cli: Self.row(["env": .table([name: .string("x")])]))
    #expect(loader.load(row).refusals.isEmpty)
  }

  @Test func `every rule fault is reported together`() {
    let document = Self.document(cli: Self.row([
      "args": .array([]),
      "model_args": .array([.string("-m")]),
      "resume_args": .array([.string("{resume}")]),
      "timeout_seconds": .integer(0),
      "env": .table(["PATH": .string("/x")]),
    ]))
    #expect(loader.load(document).refusals.count == 5)
  }
}

// MARK: - Helpers

private extension V1LoaderTests {
  /// A row with the five required keys and nothing else.
  static func row(_ extra: [String: ConfigValue] = [:]) -> [String: ConfigValue] {
    var row: [String: ConfigValue] = [
      "executable": .string("/bin/c"),
      "args": .array([.string("{task}")]),
      "task_delivery": .string("argv"),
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
