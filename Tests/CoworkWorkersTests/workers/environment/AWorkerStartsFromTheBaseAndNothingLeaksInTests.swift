import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.a-worker-starts-from-the-base-and-nothing-leaks-in")
struct AWorkerStartsFromTheBaseAndNothingLeaksInTests {
  // @use-case:workers.environment.a-worker-starts-from-the-base-and-nothing-leaks-in#unit-tests.a-minimal-row-gets-the-base-and-nothing-else
  @Test func `a minimal row gets the base and nothing else`() throws {
    let environment = try builder().build(
      for: Self.row(),
      providers: [:],
      fronting: nil,
      values: TokenValues(),
    )
    #expect(environment.variables == WorkerEnvironment.base)
    #expect(environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
  }

  // @use-case:end workers.environment.a-worker-starts-from-the-base-and-nothing-leaks-in#unit-tests.a-minimal-row-gets-the-base-and-nothing-else

  // @use-case:workers.environment.a-worker-starts-from-the-base-and-nothing-leaks-in#unit-tests.nothing-from-the-launcher-s-own-shell-leaks-in
  @Test func `nothing from the launcher's own shell leaks in`() throws {
    let builder = builder(shell: ["SECRET": "s", "HOME": "/Users/me", "TERM": "xterm"])
    let environment = try builder.build(
      for: Self.row(),
      providers: [:],
      fronting: nil,
      values: TokenValues(),
    )
    #expect(environment["SECRET"] == nil)
    #expect(environment["HOME"] == nil)
    #expect(environment["TERM"] == nil)
  }
  // @use-case:end workers.environment.a-worker-starts-from-the-base-and-nothing-leaks-in#unit-tests.nothing-from-the-launcher-s-own-shell-leaks-in
}

// MARK: - Helpers

private extension AWorkerStartsFromTheBaseAndNothingLeaksInTests {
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
