import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.drivers.detached-refuses-resolved-credentials")
struct DetachedRefusesResolvedCredentialsTests {
  // @use-case:workers.drivers.detached-refuses-resolved-credentials#unit-tests.a-credentialed-row-detaches-and-the-value-it-echoed-is-redacted-at-seal
  @Test func `a credentialed row detaches and the value it echoed is redacted at seal`()
    async throws
  {
    let secret = "secret-value-for-test-0123456789"
    let stage = try DetachedStage(
      credential: CredentialReference(variable: "KEY"),
      shell: ["KEY": secret],
    )
    let handle = try await stage.launch()
    // What the kernel writes for a worker that echoes its key on both streams.
    let streams = try #require(await stage.worker())
    try streams.output.write(contentsOf: Data(secret.utf8))
    try streams.errors.write(contentsOf: Data("err \(secret)".utf8))
    await stage.exit()
    #expect(try await handle.settled().state == .succeeded)
    let out = try await stage.output.read(.stdout, of: stage.id)
    let err = try await stage.output.read(.stderr, of: stage.id)
    #expect(out.sealed && err.sealed)
    #expect(String(decoding: out.bytes, as: UTF8.self) == "[cowork-redacted-credential]")
    #expect(String(decoding: err.bytes, as: UTF8.self) == "err [cowork-redacted-credential]")
    #expect(out.bytes.range(of: Data(secret.utf8)) == nil)
    #expect(err.bytes.range(of: Data(secret.utf8)) == nil)
  }

  // @use-case:end workers.drivers.detached-refuses-resolved-credentials#unit-tests.a-credentialed-row-detaches-and-the-value-it-echoed-is-redacted-at-seal

  // @use-case:workers.drivers.detached-refuses-resolved-credentials#unit-tests.detached-without-credential-runs
  @Test func `detached without credential runs`() async throws {
    var row = LaunchStage.minimalRow()
    row.attachment = .detached
    let stage = LaunchStage(row: row)
    #expect(try await stage.launch().settled().state == .succeeded)
  }

  // @use-case:end workers.drivers.detached-refuses-resolved-credentials#unit-tests.detached-without-credential-runs

  // @use-case:workers.drivers.detached-refuses-resolved-credentials#unit-tests.detached-interactive-refused
  @Test func `detached interactive refused`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [])
    row.attachment = .detached
    let stage = LaunchStage(row: row)
    await #expect(throws: LaunchRefusal.invalidChoice("detachedConversation")) {
      try await stage.launch(LaunchRequest(
        id: stage.id,
        intent: "detached",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(task: "task"),
        conversation: .streamJSON,
      ))
    }
  }

  // @use-case:end workers.drivers.detached-refuses-resolved-credentials#unit-tests.detached-interactive-refused

  // @use-case:workers.drivers.detached-refuses-resolved-credentials#unit-tests.a-fronted-provider-s-key-detaches-too-and-settlement-holds-it-for-the-seal
  @Test func `a fronted provider's key detaches too, and settlement holds it for the seal`()
    async throws
  {
    var row = LaunchStage.minimalRow()
    row.attachment = .detached
    row.providers = ["p"]
    let stage = LaunchStage(
      row: row,
      providers: [
        "p": Provider(
          kind: .openAICompatible,
          baseURL: "https://unused.invalid",
          credential: CredentialReference(variable: "KEY"),
        ),
      ],
      shell: ["KEY": "credential-for-test-0123456789"],
    )
    let handle = try await stage.launch(stage.request(provider: "p"))
    #expect(try await handle.settled().state == .succeeded)
    #expect(await stage.spawner.specs.count == 1)
  }
  // @use-case:end workers.drivers.detached-refuses-resolved-credentials#unit-tests.a-fronted-provider-s-key-detaches-too-and-settlement-holds-it-for-the-seal
}
