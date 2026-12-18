import Testing
@testable import CoworkConfig

@Suite("config.loading.literal-secrets-in-environment-tables-are-refused")
struct LiteralSecretsInEnvironmentTablesAreRefusedTests {
  // @use-case:config.loading.literal-secrets-in-environment-tables-are-refused#unit-tests.literal-environment-secrets-are-refused-by-path-and-never-value
  @Test(arguments: [
    ("API_KEY", "literal"),
    ("ACCESS_TOKEN", "1"),
    ("CLIENT_SECRET", "literal"),
    ("PASSWORD", "literal"),
    ("DB_PASSWORD", "literal"),
    ("api_key", "literal"),
    ("VALUE", "sk-live-secret"),
    ("VALUE", "ghp_secret"),
    ("VALUE", "github_pat_secret"),
    ("VALUE", "xoxb-secret"),
    (
      "VALUE",
      "xoxp-secret",
    ),
  ])
  func `literal environment secrets are refused by path and never value`(
    name: String,
    value: String,
  ) {
    for table in ["cli", "mcp"] {
      let refusals = V1Loader().load(Self.document(table, name, value)).refusals
      #expect(refusals.count == 1)
      #expect(refusals.first?.path == "\(table).c.env.\(name)")
      #expect(refusals.first?.message.contains(value) == false)
    }
  }

  // @use-case:end config.loading.literal-secrets-in-environment-tables-are-refused#unit-tests.literal-environment-secrets-are-refused-by-path-and-never-value

  // @use-case:config.loading.literal-secrets-in-environment-tables-are-refused#unit-tests.ordinary-literals-and-pure-runtime-tokens-are-allowed
  @Test(arguments: [
    ("C_QUIET", "1"),
    ("PATHS", "/ordinary/path"),
    ("VALUE", "token"),
    ("API_KEY", ""),
    ("API_KEY", "{model}"),
    ("VALUE", "{workspace}"),
    ("MONKEY", "banana")
  ])
  func `ordinary literals and pure runtime tokens are allowed`(name: String, value: String) {
    for table in ["cli", "mcp"] {
      #expect(V1Loader().load(Self.document(table, name, value)).refusals.isEmpty)
    }
  }
  // @use-case:end config.loading.literal-secrets-in-environment-tables-are-refused#unit-tests.ordinary-literals-and-pure-runtime-tokens-are-allowed
}

private extension LiteralSecretsInEnvironmentTablesAreRefusedTests {
  static func document(_ table: String, _ name: String, _ value: String) -> [String: ConfigValue] {
    var row: [String: ConfigValue] = ["env": .table([name: .string(value)])]
    if table == "mcp" {
      row["command"] = .string("/bin/tool")
    } else {
      row["executable"] = .string("/bin/tool")
      row["args"] = .array([.string("{task}")])
      row["task_delivery"] = .string("argv")
      row["approval"] = .string("auto")
      row["output"] = .string("raw")
      row["verdict"] = .string("exit_code")
    }
    return ["schema": .integer(1), table: .table(["c": .table(row)])]
  }
}
