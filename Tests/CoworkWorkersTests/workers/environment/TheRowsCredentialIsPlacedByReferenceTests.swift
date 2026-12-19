import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.the-rows-credential-is-placed-by-reference")
struct TheRowsCredentialIsPlacedByReferenceTests {
  // @use-case:workers.environment.the-rows-credential-is-placed-by-reference#unit-tests.the-row-s-credential-is-placed-under-its-variable-from-the-launcher-s-shell
  @Test func `the row's credential is placed under its variable, from the launcher's shell`(
  ) throws {
    var row = Self.row()
    row.credential = CredentialReference(variable: "C_TOKEN")
    let builder = builder(shell: ["C_TOKEN": "tok-123", "OTHER": "x"])
    let environment = try builder.build(
      for: row,
      providers: [:],
      fronting: nil,
      values: TokenValues(),
    )
    #expect(environment["C_TOKEN"] == "tok-123")
    #expect(environment["OTHER"] == nil)
  }

  // @use-case:end workers.environment.the-rows-credential-is-placed-by-reference#unit-tests.the-row-s-credential-is-placed-under-its-variable-from-the-launcher-s-shell

  // @use-case:workers.environment.the-rows-credential-is-placed-by-reference#unit-tests.order-of-precedence-base-then-row-env-then-credentials
  @Test func `order of precedence: base, then row env, then credentials`() throws {
    var row = Self.row()
    row.environment = ["QUIET": "1", "C_TOKEN": "from-row"]
    row.credential = CredentialReference(variable: "C_TOKEN")
    let builder = builder(shell: ["C_TOKEN": "from-shell"])
    let environment = try builder.build(
      for: row,
      providers: [:],
      fronting: nil,
      values: TokenValues(),
    )
    #expect(
      environment["PATH"] == WorkerEnvironment.base["PATH"],
      "the safe base PATH remains intact",
    )
    #expect(environment["QUIET"] == "1")
    #expect(environment["C_TOKEN"] == "from-shell", "the credential wins over a row's own value")

    row.environment["PATH"] = "/row"
    #expect(throws: EnvironmentRefusal.protectedVariable(variable: "PATH")) {
      try builder.build(for: row, providers: [:], fronting: nil, values: TokenValues())
    }
  }
  // @use-case:end workers.environment.the-rows-credential-is-placed-by-reference#unit-tests.order-of-precedence-base-then-row-env-then-credentials
}

// MARK: - Helpers

private extension TheRowsCredentialIsPlacedByReferenceTests {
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
