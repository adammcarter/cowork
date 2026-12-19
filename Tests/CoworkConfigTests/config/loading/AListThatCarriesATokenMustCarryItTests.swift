import Testing
@testable import CoworkConfig

/// A checked document becomes values, and the rules the shape cannot see are
/// refused into the same list.
@Suite("config.loading.a-list-that-carries-a-token-must-carry-it")
struct AListThatCarriesATokenMustCarryItTests {
  let loader: any ConfigurationLoading = V1Loader()

  // @use-case:config.loading.a-list-that-carries-a-token-must-carry-it#unit-tests.a-list-that-must-carry-a-token-is-refused-without-it-and-accepted-with-it-inside-a-word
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
  // @use-case:end config.loading.a-list-that-carries-a-token-must-carry-it#unit-tests.a-list-that-must-carry-a-token-is-refused-without-it-and-accepted-with-it-inside-a-word
}

// MARK: - Helpers

private extension AListThatCarriesATokenMustCarryItTests {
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
      "protocol": .string("stream_json"), "args": .array([.string("serve")]),
      "turn_seconds": .integer(5),
    ]),
  ])

  static let fullDocument = document(cli: fullRow, more: ["provider": .table(["p": .table([
    "kind": .string("anthropic"), "base_url": .string("https://api.example.com"),
    "credential": .string("env:P_KEY"),
  ])])])
}
