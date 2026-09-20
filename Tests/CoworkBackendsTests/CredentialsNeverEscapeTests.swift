//: @use-case:backends.services.credentials_never_escape
import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.services.credentials_never_escape")
struct CredentialsNeverEscapeTests {
  @Test func `reflected secret`() async throws {
    var cli = BackendFixtures.cli()
    cli.credential = CredentialReference(variable: "KEY")
    let runner = MockBackendProgram { spec in
      BackendFixtures.reply(spec.environment["KEY"] ?? "missing")
    }
    let rows = try await BackendFixtures.service(
      programs: runner,
      credentials: EnvironmentCredentials([
        "KEY": "super-secret",
        "UNDECLARED": "other",
      ]),
    ).models(
      BackendFixtures.config(cli: cli), backend: "c",
    )
    #expect(rows.first?.transcript == ["[REDACTED]"])
    #expect(await runner.specs.first?.environment["UNDECLARED"] == nil)
  }

  @Test func `escaped secret`() async throws {
    let secret = "key/\"value"
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"data":[{"id":"key\/\"value"}]}"#.utf8),
    ) }
    let rows = try await BackendFixtures.service(
      http: http,
      credentials: EnvironmentCredentials(["KEY": secret]),
    ).models(
      BackendFixtures.provider(credential: CredentialReference(variable: "KEY")), backend: "p",
    )
    #expect(try !String(decoding: JSONEncoder().encode(rows), as: UTF8.self).contains("value"))
  }

  @Test func `missing credential`() async throws {
    let rows = try await BackendFixtures.service().models(
      BackendFixtures.provider(credential: CredentialReference(variable: "KEY")), backend: "p",
    )
    #expect(rows.first?.fault == .credentialUnavailable)
  }

  @Test func `source failure is closed`() async throws {
    let credentials = MockRefusingBackendCredentials()
    let rows = try await BackendFixtures.service(credentials: credentials).models(
      BackendFixtures.provider(credential: CredentialReference(variable: "KEY")), backend: "p",
    )
    #expect(rows.first?.fault == .credentialSource)
    #expect(try !String(decoding: JSONEncoder().encode(rows), as: UTF8.self).contains("secret"))
  }

  @Test func `split output secret`() async throws {
    var cli = BackendFixtures.cli()
    cli.args = []
    cli.models = ModelListing(
      source: .commandOutput,
      args: [
        "-c",
        "printf super-; sleep .01; printf secret",
      ],
    )
    cli.credential = CredentialReference(variable: "KEY")
    let service = backendServices(credentials: EnvironmentCredentials(["KEY": "super-secret"]))
    #expect(try await service.models(BackendFixtures.config(cli: cli), backend: "c").first?
      .transcript == ["[REDACTED]"])
  }

  @Test(.soak) func `concurrent secrets`() async throws {
    try await withThrowingTaskGroup(of: Bool.self) { group in
      for index in 0 ..< 50 {
        group.addTask {
          var cli = BackendFixtures.cli()
          cli.credential = CredentialReference(variable: "KEY")
          let programs = MockBackendProgram { spec in
            BackendFixtures.reply(spec.environment["KEY"] ?? "")
          }
          let service = BackendFixtures.service(
            programs: programs,
            credentials: EnvironmentCredentials(["KEY": "secret-\(index)"]),
          )
          return try await service.models(BackendFixtures.config(cli: cli), backend: "c").first?
            .transcript == ["[REDACTED]"]
        }
      }
      for try await redacted in group {
        #expect(redacted)
      }
    }
  }

  @Test func `daemon uses session credential`() async throws {
    var cli = BackendFixtures.cli()
    cli.credential = CredentialReference(variable: "COWORK_BACKEND_PROOF_TEST_KEY")
    cli.models = ModelListing(source: .commandOutput, args: [
      "-c",
      #"printf '%s' "$COWORK_BACKEND_PROOF_TEST_KEY""#,
    ])
    let stage = try DaemonStage(afterwards: .loads(BackendFixtures.config(cli: cli)))
    let rig = DaemonRig(stage: stage)
    let (running, _) = rig.start()
    for value in [
      "first-session-secret",
      "second-session-secret",
    ] {
      let pair = SocketPair()
      let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
      await rig.acceptor.hand(SocketSession(over: DescriptorChannel(descriptor: pair.mine)))
      _ = try await client
        .attach(stage.hello(environment: ["COWORK_BACKEND_PROOF_TEST_KEY": value]))
      let result = try await client.call(.backendModels(request: "models", backend: "c"))
      if case let .backendCatalogues(rows) = result {
        #expect(rows.first?.transcript == ["[REDACTED]"])
        #expect(rows.first?.fault == nil)
      } else {
        Issue.record("missing catalogue")
      }
      await client.close()
      pair.theyHangUp()
    }
    await rig.stop(running)
  }
}

//: @use-case:end backends.services.credentials_never_escape
