import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.drivers.detached-refuses-resolved-credentials", .timeLimit(.minutes(1)))
struct DetachedRefusesResolvedCredentialsTests {
  // @use-case:workers.drivers.detached-refuses-resolved-credentials#unit-tests.a-credentialed-row-detaches-and-the-value-it-echoed-is-redacted-at-seal
  @Test func `a credentialed row detaches and the value it echoed is redacted at seal`()
    async throws
  {
    let secret = "secret-value-for-test-0123456789"
    // The worker writes its credential to the files cowork opened for it, as a
    // detached child writes straight to its kernel streams; the real detached
    // child is proven by scripts/tests/detached-journey.py.
    let root = try TemporaryRoot()
    let output = FileOutputStore(root: root.url)
    let launcher = Self.detaching(root: root, output: output, shell: ["KEY": secret]) { process in
      _ = await process.readToEnd()
      let key = process.spec.environment["KEY"] ?? ""
      guard let streams = process.spec.kernelStreams else { return .exited(70) }
      try? streams.output.write(contentsOf: Data(key.utf8))
      try? streams.errors.write(contentsOf: Data("err \(key)".utf8))
      return .exited(0)
    }
    let id = RecordStage.mint(seed: 901)
    let handle = try await launcher.launch(LaunchRequest(
      id: id,
      intent: "detached proof",
      origin: Origin(session: "detached"),
      invocation: InvocationRequest(task: "task"),
      workers: .detached,
    ), as: "c")
    #expect(try await handle.settled().state == .succeeded)
    let out = try await output.read(.stdout, of: id)
    let err = try await output.read(.stderr, of: id)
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
    await #expect(throws: LaunchRefusal.choice(.request(.detachedConversation))) {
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

private extension DetachedRefusesResolvedCredentialsTests {
  /// A launcher for one credentialed row whose worker is `program`, writing
  /// to real record files under `root`.
  static func detaching(
    root: TemporaryRoot,
    output: FileOutputStore,
    shell: [String: String],
    program: @escaping MockProgramHandle.Program,
  ) -> Launcher {
    var row = LaunchStage.minimalRow()
    row.taskDelivery = .stdinRaw
    row.args = []
    row.credential = CredentialReference(variable: "KEY")
    return Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: FileRecordStore(root: root.url),
      output: output,
      spawner: MockProgramSpawner(fallback: program),
      credentials: EnvironmentCredentials(shell),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
  }
}
