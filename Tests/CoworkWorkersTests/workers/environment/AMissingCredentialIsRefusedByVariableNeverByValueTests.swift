import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.a-missing-credential-is-refused-by-variable-never-by-value")
struct AMissingCredentialIsRefusedByVariableNeverByValueTests {
  // @use-case:workers.environment.a-missing-credential-is-refused-by-variable-never-by-value#unit-tests.a-credential-the-shell-does-not-have-is-refused-by-variable-never-by-value
  @Test func `a credential the shell does not have is refused by variable, never by value`() {
    var row = Self.row()
    row.credential = CredentialReference(variable: "C_TOKEN")
    #expect(throws: EnvironmentRefusal.credentialUnavailable(variable: "C_TOKEN")) {
      try builder().build(for: row, providers: [:], fronting: nil, values: TokenValues())
    }
  }
  // @use-case:end workers.environment.a-missing-credential-is-refused-by-variable-never-by-value#unit-tests.a-credential-the-shell-does-not-have-is-refused-by-variable-never-by-value
}

// MARK: - Helpers

private extension AMissingCredentialIsRefusedByVariableNeverByValueTests {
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
