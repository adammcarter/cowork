import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.services.credentials-never-escape", .timeLimit(.minutes(1)))
struct CredentialsNeverEscapeTests {
  // @use-case:backends.services.credentials-never-escape#unit-tests.reflected-secret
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

  // @use-case:end backends.services.credentials-never-escape#unit-tests.reflected-secret

  // @use-case:backends.services.credentials-never-escape#unit-tests.escaped-secret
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

  // @use-case:end backends.services.credentials-never-escape#unit-tests.escaped-secret

  // @use-case:backends.services.credentials-never-escape#unit-tests.missing-credential
  @Test func `missing credential`() async throws {
    let rows = try await BackendFixtures.service().models(
      BackendFixtures.provider(credential: CredentialReference(variable: "KEY")), backend: "p",
    )
    #expect(rows.first?.fault == .credentialUnavailable)
  }

  // @use-case:end backends.services.credentials-never-escape#unit-tests.missing-credential

  // @use-case:backends.services.credentials-never-escape#unit-tests.source-failure-is-closed
  @Test func `source failure is closed`() async throws {
    let credentials = MockRefusingBackendCredentials()
    let rows = try await BackendFixtures.service(credentials: credentials).models(
      BackendFixtures.provider(credential: CredentialReference(variable: "KEY")), backend: "p",
    )
    #expect(rows.first?.fault == .credentialSource)
    #expect(try !String(decoding: JSONEncoder().encode(rows), as: UTF8.self).contains("secret"))
  }

  // @use-case:end backends.services.credentials-never-escape#unit-tests.source-failure-is-closed

  // @use-case:backends.services.credentials-never-escape#unit-tests.split-output-secret
  @Test func `split output secret`() async throws {
    var cli = BackendFixtures.cli()
    cli.args = []
    cli.models = ModelListing(source: .commandOutput, args: [])
    cli.credential = CredentialReference(variable: "KEY")
    // The secret arrives split across two reads, as a pipe can deliver it.
    let lister = MockChunkedProcess([
      .output(.stdout, Data("super-".utf8)),
      .output(.stdout, Data("secret".utf8)),
      .exited(0),
    ])
    let service = backendServices(
      programs: backendProgramRunner(spawner: lister, clock: ManualClock()),
      credentials: EnvironmentCredentials(["KEY": "super-secret"]),
      clock: ManualClock(),
    )
    #expect(try await service.models(BackendFixtures.config(cli: cli), backend: "c").first?
      .transcript == ["[REDACTED]"])
  }

  // @use-case:end backends.services.credentials-never-escape#unit-tests.split-output-secret

  // @use-case:backends.services.credentials-never-escape#unit-tests.concurrent-secrets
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

  // @use-case:end backends.services.credentials-never-escape#unit-tests.concurrent-secrets

  // @use-case:backends.services.credentials-never-escape#unit-tests.daemon-uses-session-credential
  @Test func `daemon uses session credential`() async throws {
    var cli = BackendFixtures.cli()
    cli.credential = CredentialReference(variable: "COWORK_BACKEND_PROOF_TEST_KEY")
    cli.models = ModelListing(source: .commandOutput, args: [])
    // The lister says back the credential it was handed, as a program that
    // echoes its environment would.
    let programs = MockBackendProgram { spec in
      BackendFixtures.reply(spec.environment["COWORK_BACKEND_PROOF_TEST_KEY"] ?? "missing")
    }
    let stage = try DaemonStage(afterwards: .loads(BackendFixtures.config(cli: cli)))
    let rig = DaemonRig(stage: stage, backendPrograms: programs)
    let (running, _) = rig.start()
    for value in [
      "first-session-secret",
      "second-session-secret",
    ] {
      let pair = SocketPair()
      let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
      await rig.acceptor.hand(SocketSession(
        over: DescriptorChannel(descriptor: pair.mine),
        clock: ManualClock(),
      ))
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
    // Each session's listing ran with that session's own credential.
    #expect(await programs.specs.map { $0.environment["COWORK_BACKEND_PROOF_TEST_KEY"] } == [
      "first-session-secret",
      "second-session-secret",
    ])
    await rig.stop(running)
  }
  // @use-case:end backends.services.credentials-never-escape#unit-tests.daemon-uses-session-credential
}
