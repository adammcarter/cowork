import Testing
@testable import CoworkConfig

/// A checked document becomes values, and the rules the shape cannot see are
/// refused into the same list.
@Suite("config.loading.task-is-one-whole-argument-under-argv")
struct TaskIsOneWholeArgumentUnderArgvTests {
  let loader: any ConfigurationLoading = V1Loader()

  // @use-case:config.loading.task-is-one-whole-argument-under-argv#unit-tests.argv-delivery-accepts-args-holding-task-as-a-whole-element
  @Test(arguments: [
    ["-p", "{task}"], ["{task}"], ["--prefix={task}", "{task}"],
  ])
  func `argv delivery accepts args holding {task} as a whole element`(args: [String]) {
    let document = Self.document(cli: Self.row(["args": .array(args.map(ConfigValue.string))]))
    #expect(loader.load(document).refusals.isEmpty)
  }

  // @use-case:end config.loading.task-is-one-whole-argument-under-argv#unit-tests.argv-delivery-accepts-args-holding-task-as-a-whole-element

  // @use-case:config.loading.task-is-one-whole-argument-under-argv#unit-tests.argv-delivery-refuses-args-without-task-as-a-whole-element
  @Test(arguments: [[String](), ["-p"], ["--task={task}"], ["{ task }"], ["{TASK}"]])
  func `argv delivery refuses args without {task} as a whole element`(args: [String]) {
    let document = Self.document(cli: Self.row(["args": .array(args.map(ConfigValue.string))]))
    #expect(loader.load(document).refusals == [.taskNotAWholeArgument(at: "cli.c.args")])
  }

  // @use-case:end config.loading.task-is-one-whole-argument-under-argv#unit-tests.argv-delivery-refuses-args-without-task-as-a-whole-element

  // @use-case:config.loading.task-is-one-whole-argument-under-argv#unit-tests.stdin-delivery-does-not-need-task-in-args
  @Test func `stdin delivery does not need {task} in args`() {
    let document = Self.document(cli: Self.row([
      "args": .array([.string("-p")]), "task_delivery": .string("stdin_raw"),
      "approval": .string("auto"),
    ]))
    #expect(loader.load(document).refusals.isEmpty)
  }
  // @use-case:end config.loading.task-is-one-whole-argument-under-argv#unit-tests.stdin-delivery-does-not-need-task-in-args
}

// MARK: - Helpers

private extension TaskIsOneWholeArgumentUnderArgvTests {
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
