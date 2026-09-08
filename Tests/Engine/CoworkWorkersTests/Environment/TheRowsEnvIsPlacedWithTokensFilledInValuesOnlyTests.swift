//: @use-case:workers.environment.the_rows_env_is_placed_with_tokens_filled_in_values_only
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.the_rows_env_is_placed_with_tokens_filled_in_values_only")
struct TheRowsEnvIsPlacedWithTokensFilledInValuesOnlyTests {
  @Test func `the row's env entries are placed, with tokens filled in values only`() throws {
    var row = Self.row()
    row.environment = ["ORACLE_AGENT": "{model}", "QUIET": "1"]
    let environment = try builder().build(
      for: row, providers: [:], fronting: nil, values: TokenValues([
        .model: "opus",
        .effort: "high",
      ]),
    )
    #expect(environment["ORACLE_AGENT"] == "opus")
    #expect(environment["QUIET"] == "1")
  }

  /// A token in a KEY is not filled, and it is not left as written either: a
  /// key is a bare identifier, so `{model}` is refused as a malformed name.
  @Test func `a token in a key is refused, never filled`() throws {
    var row = Self.row()
    row.environment = ["{model}": "{effort}"]
    #expect(throws: EnvironmentRefusal.invalidVariable(variable: "{model}")) {
      try builder().build(
        for: row, providers: [:], fronting: nil, values: TokenValues([
          .model: "opus",
          .effort: "high",
        ]),
      )
    }
  }

  @Test(arguments: Hostile.strings)
  func `a hostile value is carried verbatim`(value: String) throws {
    var row = Self.row()
    row.environment = ["V": value]
    let environment = try builder().build(
      for: row,
      providers: [:],
      fronting: nil,
      values: TokenValues(),
    )
    #expect(environment["V"] == value)
  }
}

// MARK: - Helpers

private extension TheRowsEnvIsPlacedWithTokensFilledInValuesOnlyTests {
  static let providers: [String: any ProviderDescribing] = [
    "nvidia": Provider(
      kind: .openAICompatible,
      baseURL: "https://n",
      credential: CredentialReference(variable: "NVIDIA_KEY"),
    ),
    "omlx": Provider(
      kind: .openAICompatible,
      baseURL: "https://o",
      credential: CredentialReference(variable: "OMLX_KEY"),
    ),
    "local": Provider(kind: .openAICompatible, baseURL: "http://l"),
  ]

  static func row() -> CLI {
    CLI(
      executable: "/bin/c",
      args: ["{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
  }

  func builder(shell: [String: String] = [:]) -> any EnvironmentBuilding {
    EnvironmentBuilder(credentials: EnvironmentCredentials(shell))
  }
}

//: @use-case:end workers.environment.the_rows_env_is_placed_with_tokens_filled_in_values_only
