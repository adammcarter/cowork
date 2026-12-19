import CoworkConfig
import CoworkWorkers
import Testing

@Suite("config.parity.credential-destination")
struct CredentialDestinationTests {
  // @use-case:config.parity.credential-destination#unit-tests.distinct-destination
  @Test func `distinct destination`() throws {
    let doc = try TOMLDocumentReader().read("""
    schema = 1

    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    credential = "env:SOURCE_TOKEN"
    credential_destination = "DESTINATION_TOKEN"
    """)
    guard case let .loaded(config) = V1Loader().load(doc) else {
      Issue.record("Destination refused")
      return
    }
    let row = try #require(config.clis["worker"])
    let env =
      try EnvironmentBuilder(credentials: EnvironmentCredentials(["SOURCE_TOKEN": "secret-value"]))
        .build(for: row, providers: [:], fronting: nil, values: TokenValues())
    #expect(env.variables["DESTINATION_TOKEN"] == "secret-value")
    #expect(env.variables["SOURCE_TOKEN"] == nil)
  }

  // @use-case:end config.parity.credential-destination#unit-tests.distinct-destination

  // @use-case:config.parity.credential-destination#unit-tests.invalid-destination
  @Test(arguments: ["PATH", "LD_PRELOAD", "not-valid"])
  func `invalid destination`(_ destination: String) throws {
    let doc = try TOMLDocumentReader().read("""
    schema = 1

    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    credential = "env:SOURCE_TOKEN"
    credential_destination = "\(destination)"
    """)
    guard case let .refused(faults) = V1Loader().load(doc) else {
      Issue.record("Invalid destination accepted")
      return
    }
    #expect(faults.contains { $0.path == "cli.worker.credential_destination" })
  }

  // @use-case:end config.parity.credential-destination#unit-tests.invalid-destination

  // @use-case:config.parity.credential-destination#unit-tests.fronted-credential-replaces-row-source
  @Test func `fronted credential replaces row source`() throws {
    var row = CLI(
      executable: "/bin/cat",
      args: [],
      taskDelivery: .stdinRaw,
      output: .raw,
      verdict: .exitCode,
    )
    row.credential = CredentialReference(reference: "env:UNAVAILABLE_TOKEN")
    row.credentialEnvironment = "DESTINATION_TOKEN"
    row.providers = ["p"]
    let provider = Provider(
      kind: .openAICompatible,
      baseURL: "https://example.invalid",
      credential: CredentialReference(reference: "env:PROVIDER_TOKEN"),
    )
    let env =
      try EnvironmentBuilder(
        credentials: EnvironmentCredentials(["PROVIDER_TOKEN": "fronted-secret"]),
      )
      .build(for: row, providers: ["p": provider], fronting: "p", values: TokenValues())
    #expect(env.variables["DESTINATION_TOKEN"] == "fronted-secret")
    #expect(env.variables["PROVIDER_TOKEN"] == nil)
    #expect(env.variables["UNAVAILABLE_TOKEN"] == nil)
  }

  // @use-case:end config.parity.credential-destination#unit-tests.fronted-credential-replaces-row-source

  // @use-case:config.parity.credential-destination#unit-tests.destination-changes-resume-fingerprint
  @Test func `destination changes resume fingerprint`() throws {
    var row = CLI(
      executable: "/bin/cat",
      args: [],
      taskDelivery: .stdinRaw,
      output: .raw,
      verdict: .exitCode,
    )
    row.credential = CredentialReference(reference: "env:SOURCE_TOKEN")
    let before = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      clis: ["c": row],
    )
    row.credentialEnvironment = "DESTINATION_TOKEN"
    let after = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      clis: ["c": row],
    )
    #expect(try backendFingerprinter().fingerprint("c", in: before) != backendFingerprinter()
      .fingerprint(
        "c",
        in: after,
      ))
  }
  // @use-case:end config.parity.credential-destination#unit-tests.destination-changes-resume-fingerprint
}
