//: @use-case:workers.environment.a_worker_starts_from_the_base_and_nothing_leaks_in
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
@Suite("workers.environment.a_worker_starts_from_the_base_and_nothing_leaks_in")
struct AWorkerStartsFromTheBaseAndNothingLeaksInTests {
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

//: @use-case:end workers.environment.a_worker_starts_from_the_base_and_nothing_leaks_in
