import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.a-fronted-providers-key-is-placed-and-no-others")
struct AFrontedProvidersKeyIsPlacedAndNoOthersTests {
  // @use-case:workers.environment.a-fronted-providers-key-is-placed-and-no-others#unit-tests.a-fronted-provider-s-key-is-placed-and-no-other-provider-s
  @Test func `a fronted provider's key is placed, and no other provider's`() throws {
    var row = Self.row()
    row.providers = ["nvidia", "opal"]
    let builder = builder(shell: ["NVIDIA_KEY": "n", "OPAL_KEY": "o", "QWEN_KEY": "q"])
    let environment = try builder.build(
      for: row, providers: Self.providers, fronting: "nvidia", values: TokenValues(),
    )
    #expect(environment["NVIDIA_KEY"] == "n")
    #expect(environment["OPAL_KEY"] == nil)
    #expect(environment["QWEN_KEY"] == nil)
  }

  // @use-case:end workers.environment.a-fronted-providers-key-is-placed-and-no-others#unit-tests.a-fronted-provider-s-key-is-placed-and-no-other-provider-s

  // @use-case:workers.environment.a-fronted-providers-key-is-placed-and-no-others#unit-tests.a-bare-dispatch-to-a-fronting-row-places-no-provider-key
  @Test func `a bare dispatch to a fronting row places no provider key`() throws {
    var row = Self.row()
    row.providers = ["nvidia"]
    let builder = builder(shell: ["NVIDIA_KEY": "n"])
    let environment = try builder.build(
      for: row,
      providers: Self.providers,
      fronting: nil,
      values: TokenValues(),
    )
    #expect(environment["NVIDIA_KEY"] == nil)
  }

  // @use-case:end workers.environment.a-fronted-providers-key-is-placed-and-no-others#unit-tests.a-bare-dispatch-to-a-fronting-row-places-no-provider-key

  // @use-case:workers.environment.a-fronted-providers-key-is-placed-and-no-others#unit-tests.a-fronted-provider-with-no-credential-places-nothing-and-refuses-nothing
  @Test func `a fronted provider with no credential places nothing and refuses nothing`() throws {
    var row = Self.row()
    row.providers = ["local"]
    let environment = try builder().build(
      for: row, providers: Self.providers, fronting: "local", values: TokenValues(),
    )
    #expect(environment.variables == WorkerEnvironment.base)
  }
  // @use-case:end workers.environment.a-fronted-providers-key-is-placed-and-no-others#unit-tests.a-fronted-provider-with-no-credential-places-nothing-and-refuses-nothing
}

// MARK: - Helpers

private extension AFrontedProvidersKeyIsPlacedAndNoOthersTests {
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
