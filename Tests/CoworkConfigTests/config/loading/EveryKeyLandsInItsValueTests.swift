import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// A checked document becomes values, and the rules the shape cannot see are
/// refused into the same list.
@Suite("config.loading.every-key-lands-in-its-value")
struct EveryKeyLandsInItsValueTests {
  let loader: any ConfigurationLoading = V1Loader()

  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.loading.every-key-lands-in-its-value#unit-tests.a-minimal-row-loads-with-its-five-values-and-nothing-invented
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
    #expect(
      configuration.general.attachment == .detached,
      "the default: a hang-up leaves work running",
    )
    #expect(configuration.schemaVersion == 1)
  }

  // @use-case:end config.loading.every-key-lands-in-its-value#unit-tests.a-minimal-row-loads-with-its-five-values-and-nothing-invented

  // @use-case:config.loading.every-key-lands-in-its-value#unit-tests.every-cli-key-lands-in-its-value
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

  // @use-case:end config.loading.every-key-lands-in-its-value#unit-tests.every-cli-key-lands-in-its-value

  // @use-case:config.loading.every-key-lands-in-its-value#unit-tests.a-row-s-subtables-and-a-provider-land-in-their-values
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

  // @use-case:end config.loading.every-key-lands-in-its-value#unit-tests.a-row-s-subtables-and-a-provider-land-in-their-values

  // @use-case:config.loading.every-key-lands-in-its-value#unit-tests.general-servers-profiles-retention-and-roles-load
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

  // @use-case:end config.loading.every-key-lands-in-its-value#unit-tests.general-servers-profiles-retention-and-roles-load

  // @use-case:config.loading.every-key-lands-in-its-value#unit-tests.a-thousand-rows-with-thirty-keys-each-validate-in-bounded-time
  @Test(.soak) func `a thousand rows with thirty keys each validate in bounded time`() throws {
    var text = "schema = 1\n"
    for row in 0 ..< 1000 {
      text += """

      [cli.row\(row)]
      executable = "/bin/true"
      args = ["a", "b", "{task}"]
      task_delivery = "argv"
      approval = "auto"
      output = "raw"
      verdict = "exit_code"
      model_args = ["-m", "{model}"]
      effort_args = ["-e", "{effort}"]
      workspace_args = ["-C", "{workspace}"]
      resume_args = ["-r", "{resume}"]
      continuation_field = "id"
      timeout_seconds = \(row + 1)
      credential = "env:KEY_\(row)"

        [cli.row\(row).env]
      """
      for entry in 0 ..< 17 {
        text += "\n  V\(entry) = \"\(entry)\""
      }
      text += "\n"
    }
    let started = Date()
    let document = try reader.read(text)
    let refusals = KnownSchemas.shipped.refusals(in: document)
    let elapsed = Date().timeIntervalSince(started)
    #expect(refusals.isEmpty)
    #expect(elapsed < 5, "read and validated in \(elapsed)s")
  }
  // @use-case:end config.loading.every-key-lands-in-its-value#unit-tests.a-thousand-rows-with-thirty-keys-each-validate-in-bounded-time
}

// MARK: - Helpers

private extension EveryKeyLandsInItsValueTests {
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
