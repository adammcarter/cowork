import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.an-unfronted-or-undeclared-provider-is-refused-by-name")
struct AnUnfrontedOrUndeclaredProviderIsRefusedByNameTests {
  // @use-case:workers.environment.an-unfronted-or-undeclared-provider-is-refused-by-name#unit-tests.a-provider-the-row-does-not-front-is-refused-by-name
  @Test func `a provider the row does not front is refused by name`() {
    var row = Self.row()
    row.providers = ["nvidia"]
    #expect(throws: EnvironmentRefusal.providerNotFronted("opal")) {
      try builder().build(
        for: row,
        providers: Self.providers,
        fronting: "opal",
        values: TokenValues(),
      )
    }
  }

  // @use-case:end workers.environment.an-unfronted-or-undeclared-provider-is-refused-by-name#unit-tests.a-provider-the-row-does-not-front-is-refused-by-name

  // @use-case:workers.environment.an-unfronted-or-undeclared-provider-is-refused-by-name#unit-tests.a-provider-nobody-declared-is-refused-by-name
  @Test func `a provider nobody declared is refused by name`() {
    #expect(throws: EnvironmentRefusal.unknownProvider("nobody")) {
      try builder().build(
        for: Self.row(),
        providers: Self.providers,
        fronting: "nobody",
        values: TokenValues(),
      )
    }
  }
  // @use-case:end workers.environment.an-unfronted-or-undeclared-provider-is-refused-by-name#unit-tests.a-provider-nobody-declared-is-refused-by-name
}

// MARK: - Helpers

private extension AnUnfrontedOrUndeclaredProviderIsRefusedByNameTests {
  static let providers: [String: any ProviderDescribing] = [
    "nvidia": Provider(
      kind: .openAICompatible,
      baseURL: "https://n",
      credential: CredentialReference(variable: "NVIDIA_KEY"),
    ),
    "opal": Provider(
      kind: .openAICompatible,
      baseURL: "https://o",
      credential: CredentialReference(variable: "OPAL_KEY"),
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
