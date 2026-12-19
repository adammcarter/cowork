import Testing
@testable import CoworkConfig

/// A row's mcp_variable is a plain, unprotected name no other key of the row
/// sets, beside no other carrier, with a JSON format and a JSON object base.
@Suite("config.loading.a-carrier-variable-is-checked-at-start-up")
struct ACarrierVariableIsCheckedAtStartUpTests {
  let loader: any ConfigurationLoading = V1Loader()

  // @use-case:config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.a-whole-variable-row-loads
  @Test func `a whole variable row loads, every value landing in the row`() throws {
    let outcome = loader.load(Self.document(cli: Self.row(Self.variable)))
    #expect(outcome.refusals.isEmpty)
    let row = try #require(outcome.configuration?.clis["c"])
    #expect(row.mcpVariable == "HARNESS_CONFIG_CONTENT")
    #expect(row.mcpVariableFormat == .mcpLocalServersJSON)
    #expect(row.mcpVariableBase == Self.base)
    #expect(row.supportsToolServers)
  }

  // @use-case:end config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.a-whole-variable-row-loads

  // @use-case:config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.each-companion-and-each-other-carrier-is-named
  @Test func `mcp_variable needs its format, and its companions need it`() {
    #expect(refusals(["mcp_variable": .string("HARNESS_CONFIG_CONTENT")]) == [
      .requires(at: "cli.c.mcp_variable", other: "mcp_variable_format"),
    ])
    #expect(refusals(["mcp_variable_format": .string("mcp_local_servers_json")]) == [
      .requires(at: "cli.c.mcp_variable_format", other: "mcp_variable"),
    ])
    #expect(refusals(["mcp_variable_base": .string(Self.base)]) == [
      .requires(at: "cli.c.mcp_variable_base", other: "mcp_variable"),
    ])
  }

  @Test(arguments: [
    ("mcp_file", ConfigValue.string(".c/s.json")),
    ("mcp_args", .array([.string("{mcp_config}")])),
    ("mcp_server_args", .array([.string("{mcp_name}")])),
    ("mcp_env_args", .array([.string("{mcp_env_key}")])),
  ])
  func `mcp_variable cannot sit beside another carrier`(_ key: String, _ value: ConfigValue) {
    var extra = Self.variable
    extra[key] = value
    if key == "mcp_file" {
      extra["mcp_file_format"] = .string("mcp_servers_json")
    }
    #expect(refusals(extra) == [.conflicts(at: "cli.c.mcp_variable", with: key)])
  }

  // @use-case:end config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.each-companion-and-each-other-carrier-is-named

  // @use-case:config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.a-name-cowork-cannot-set-or-that-collides-is-refused
  @Test func `a name that is not plain, or is protected, is refused`() {
    #expect(refusals(Self.variable(named: "lower_case")) == [
      .invalidEnvironmentVariable(at: "cli.c.mcp_variable"),
    ])
    #expect(refusals(Self.variable(named: "A.B")) == [
      .invalidEnvironmentVariable(at: "cli.c.mcp_variable"),
    ])
    #expect(refusals(Self.variable(named: "PATH")) == [
      .protectedVariable(at: "cli.c.mcp_variable"),
    ])
  }

  @Test func `a name another key of the row sets is refused as conflicting with it`() {
    var env = Self.variable
    env["env"] = .table(["HARNESS_CONFIG_CONTENT": .string("{}")])
    #expect(refusals(env) == [
      .conflicts(at: "cli.c.mcp_variable", with: "env.HARNESS_CONFIG_CONTENT"),
    ])

    var destination = Self.variable
    destination["credential"] = .string("env:C_KEY")
    destination["credential_destination"] = .string("HARNESS_CONFIG_CONTENT")
    #expect(refusals(destination) == [
      .conflicts(at: "cli.c.mcp_variable", with: "credential_destination"),
    ])

    var isolate = Self.variable
    isolate["isolate"] = .table([
      "var": .string("HARNESS_CONFIG_CONTENT"),
      "seed": .string("~/.c/a"),
    ])
    #expect(refusals(isolate) == [
      .conflicts(at: "cli.c.mcp_variable", with: "isolate.var"),
    ])
  }

  // @use-case:end config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.a-name-cowork-cannot-set-or-that-collides-is-refused

  // @use-case:config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.a-base-that-is-not-an-object-for-cowork-s-servers-is-refused
  @Test(arguments: [
    "not json",
    "[1, 2]",
    "\"text\"",
  ])
  func `a base that is not one JSON object is refused`(_ base: String) {
    var extra = Self.variable
    extra["mcp_variable_base"] = .string(base)
    #expect(refusals(extra) == [.notAJSONObject(at: "cli.c.mcp_variable_base")])
  }

  @Test(arguments: [
    ("mcp_local_servers_json", "mcp"),
    ("mcp_servers_json", "mcpServers"),
  ])
  func `a base that sets the format's own servers key is refused`(_ format: String, _ key: String) {
    var extra = Self.variable
    extra["mcp_variable_format"] = .string(format)
    extra["mcp_variable_base"] = .string("{\"\(key)\": {}}")
    #expect(refusals(extra) == [.conflicts(at: "cli.c.mcp_variable_base", with: key)])
  }
  // @use-case:end config.loading.a-carrier-variable-is-checked-at-start-up#unit-tests.a-base-that-is-not-an-object-for-cowork-s-servers-is-refused
}

// MARK: - Helpers

private extension ACarrierVariableIsCheckedAtStartUpTests {
  static let base = #"{"permissions": [{"action": "subagent", "resource": "*", "effect": "deny"}]}"#

  static let variable: [String: ConfigValue] = variable(named: "HARNESS_CONFIG_CONTENT")

  static func variable(named name: String) -> [String: ConfigValue] {
    [
      "mcp_variable": .string(name),
      "mcp_variable_format": .string("mcp_local_servers_json"),
      "mcp_variable_base": .string(base),
    ]
  }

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

  static func document(cli: [String: ConfigValue]) -> [String: ConfigValue] {
    ["schema": .integer(1), "cli": .table(["c": .table(cli)])]
  }

  func refusals(_ extra: [String: ConfigValue]) -> [Refusal] {
    loader.load(Self.document(cli: Self.row(extra))).refusals
  }
}
