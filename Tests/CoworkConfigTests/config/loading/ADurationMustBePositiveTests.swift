import Testing
@testable import CoworkConfig

/// A checked document becomes values, and the rules the shape cannot see are
/// refused into the same list.
@Suite("config.loading.a-duration-must-be-positive")
struct ADurationMustBePositiveTests {
  let loader: any ConfigurationLoading = V1Loader()

  // @use-case:config.loading.a-duration-must-be-positive#unit-tests.a-timeout-that-is-not-positive-is-refused-with-the-number
  @Test(arguments: [0, -1, -600])
  func `a timeout that is not positive is refused with the number`(seconds: Int) {
    let document = Self.document(cli: Self.row(["timeout_seconds": .integer(seconds)]))
    #expect(loader.load(document).refusals == [.notPositive(
      at: "cli.c.timeout_seconds",
      found: seconds,
    )])
  }

  // @use-case:end config.loading.a-duration-must-be-positive#unit-tests.a-timeout-that-is-not-positive-is-refused-with-the-number

  // @use-case:config.loading.a-duration-must-be-positive#unit-tests.a-session-bound-that-is-not-positive-is-refused
  @Test(arguments: ["turn_seconds", "input_wait_seconds", "total_seconds"])
  func `a session bound that is not positive is refused`(key: String) {
    let document = Self.document(cli: Self.row(["session": .table([
      "protocol": .string("stream_json"), "args": .array([]), key: .integer(0),
    ])]))
    #expect(loader.load(document).refusals == [.notPositive(at: "cli.c.session.\(key)", found: 0)])
  }
  // @use-case:end config.loading.a-duration-must-be-positive#unit-tests.a-session-bound-that-is-not-positive-is-refused
}

// MARK: - Helpers

private extension ADurationMustBePositiveTests {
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
