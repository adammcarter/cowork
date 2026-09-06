import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker starts with a closed environment built from nothing: the base, the
/// row's own entries filled, its credential, and one fronted provider's key.
struct EnvironmentBuilderTests {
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

  @Test func `the row's env entries are placed, with tokens filled in values only`() throws {
    var row = Self.row()
    row.environment = ["ORACLE_AGENT": "{model}", "{model}": "{effort}", "QUIET": "1"]
    let environment = try builder().build(
      for: row, providers: [:], fronting: nil, values: TokenValues([
        .model: "opus",
        .effort: "high",
      ]),
    )
    #expect(environment["ORACLE_AGENT"] == "opus")
    #expect(environment["{model}"] == "high")
    #expect(environment["QUIET"] == "1")
  }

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

  @Test func `a credential the shell does not have is refused by variable, never by value`() {
    var row = Self.row()
    row.credential = CredentialReference(variable: "C_TOKEN")
    #expect(throws: EnvironmentRefusal.credentialUnavailable(variable: "C_TOKEN")) {
      try builder().build(for: row, providers: [:], fronting: nil, values: TokenValues())
    }
  }

  @Test func `a fronted provider's key is placed, and no other provider's`() throws {
    var row = Self.row()
    row.providers = ["nvidia", "omlx"]
    let builder = builder(shell: ["NVIDIA_KEY": "n", "OMLX_KEY": "o", "QWEN_KEY": "q"])
    let environment = try builder.build(
      for: row, providers: Self.providers, fronting: "nvidia", values: TokenValues(),
    )
    #expect(environment["NVIDIA_KEY"] == "n")
    #expect(environment["OMLX_KEY"] == nil)
    #expect(environment["QWEN_KEY"] == nil)
  }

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

  @Test func `a provider the row does not front is refused by name`() {
    var row = Self.row()
    row.providers = ["nvidia"]
    #expect(throws: EnvironmentRefusal.providerNotFronted("omlx")) {
      try builder().build(
        for: row,
        providers: Self.providers,
        fronting: "omlx",
        values: TokenValues(),
      )
    }
  }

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

  @Test func `a fronted provider with no credential places nothing and refuses nothing`() throws {
    var row = Self.row()
    row.providers = ["local"]
    let environment = try builder().build(
      for: row, providers: Self.providers, fronting: "local", values: TokenValues(),
    )
    #expect(environment.variables == WorkerEnvironment.base)
  }

  @Test func `order of precedence: base, then row env, then credentials`() throws {
    var row = Self.row()
    row.environment = ["PATH": "/row", "C_TOKEN": "from-row"]
    row.credential = CredentialReference(variable: "C_TOKEN")
    let builder = builder(shell: ["C_TOKEN": "from-shell"])
    let environment = try builder.build(
      for: row,
      providers: [:],
      fronting: nil,
      values: TokenValues(),
    )
    #expect(
      environment["PATH"] == "/row",
      "a row may restate PATH; the loader already refused protected names",
    )
    #expect(environment["C_TOKEN"] == "from-shell", "the credential wins over a row's own value")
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

private extension EnvironmentBuilderTests {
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
