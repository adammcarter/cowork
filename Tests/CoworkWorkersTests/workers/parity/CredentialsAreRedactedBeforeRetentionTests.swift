import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.parity.credentials-are-redacted-before-retention", .timeLimit(.minutes(1)))
struct CredentialsAreRedactedBeforeRetentionTests {
  // @use-case:workers.parity.credentials-are-redacted-before-retention#unit-tests.every-split-is-redacted-before-either-retention-boundary
  @Test(arguments: 1 ..< 24, [1, 8, 64, 4096])
  func `every split is redacted before either retention boundary`(
    split: Int,
    ceiling: Int,
  ) async throws {
    let secret = "credential-abcdefghijklmnop"
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "WORKER_KEY")
    let bytes = Data(secret.utf8)
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, Data("prefix ".utf8) + bytes.prefix(split)),
        .output(.stderr, bytes.prefix(split)),
        .output(.stdout, bytes.dropFirst(split)),
        .output(.stderr, bytes.dropFirst(split)),
        .exited(0),
      ],
      shell: ["WORKER_KEY": secret],
      ceiling: ceiling,
    )
    _ = try await stage.run()
    for stream in WorkerStream.allCases {
      let kept = await stage.output.read(
        stream,
        of: stage.id,
      ).bytes
      let expected = Data((stream == .stdout ? "prefix " : "").utf8)
        + Data("[cowork-redacted-credential]".utf8)
      #expect(kept == Data(expected.suffix(ceiling)))
    }
  }

  // @use-case:end workers.parity.credentials-are-redacted-before-retention#unit-tests.every-split-is-redacted-before-either-retention-boundary

  // @use-case:workers.parity.credentials-are-redacted-before-retention#unit-tests.the-redaction-protocol-owns-both-publication-paths
  @Test func `the redaction protocol owns both publication paths`() {
    var capture = WorkerCapture(redactor: MockRedactor())
    #expect(capture.consume(
      Data("private".utf8),
      stream: .stdout,
    ) == Data("safe".utf8))
    #expect(capture.consume(
      Data("private".utf8),
      stream: .stderr,
    ) == Data("safe".utf8))
    let final = capture.finish()
    #expect(final[.stdout] == Data("end".utf8))
    #expect(final[.stderr] == Data("end".utf8))
  }

  // @use-case:end workers.parity.credentials-are-redacted-before-retention#unit-tests.the-redaction-protocol-owns-both-publication-paths

  // @use-case:workers.parity.credentials-are-redacted-before-retention#unit-tests.longest-adjacent-secrets-unicode-and-binary-remain-chunk-invariant
  @Test func `longest adjacent secrets unicode and binary remain chunk invariant`() {
    let short = "credential-abcdefghijklmnop"
    let long = short + "-longer"
    let unicode = "秘密の認証情報パスワード"
    let input = Data([255, 0]) + Data((long + short + unicode + " fine").utf8)
    var redactor = credentialRedactor(secrets: [short, long, unicode])
    var actual = Data()
    for byte in input {
      actual.append(redactor.consume(Data([byte])))
    }
    actual.append(redactor.finish())
    #expect(actual == Data([255, 0]) + Data((String(
      repeating: "[cowork-redacted-credential]",
      count: 3,
    ) + " fine").utf8))
  }

  // @use-case:end workers.parity.credentials-are-redacted-before-retention#unit-tests.longest-adjacent-secrets-unicode-and-binary-remain-chunk-invariant

  // @use-case:workers.parity.credentials-are-redacted-before-retention#unit-tests.many-chunks-never-expose-a-credential-at-a-live-boundary
  @Test(.soak) func `many chunks never expose a credential at a live boundary`() {
    let secret = "credential-abcdefghijklmnop"
    var redactor = credentialRedactor(secrets: [secret])
    var bytes = Data()
    for _ in 0 ..< 10000 {
      bytes.append(redactor.consume(Data(secret.prefix(10).utf8)))
      #expect(!String(
        decoding: bytes,
        as: UTF8.self,
      ).contains(secret.prefix(12)))
      bytes.append(redactor.consume(Data(secret.dropFirst(10).utf8)))
      bytes = Data(bytes.suffix(128))
    }
    bytes.append(redactor.finish())
    #expect(!String(
      decoding: bytes,
      as: UTF8.self,
    ).contains(secret))
  }

  // @use-case:end workers.parity.credentials-are-redacted-before-retention#unit-tests.many-chunks-never-expose-a-credential-at-a-live-boundary

  // @use-case:workers.parity.credentials-are-redacted-before-retention#unit-tests.a-real-process-writes-only-redacted-bytes-to-durable-streams
  @Test func `a worker writes only redacted bytes to durable streams`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "WORKER_KEY")
    // The credential split across two writes on stdout, and read back from
    // the worker's own environment onto stderr.
    let spawner = MockProgramSpawner { process in
      await process.say(Data("head credential-ab".utf8))
      await process.say(Data("cdefghijklmnop tail".utf8))
      let key = process.spec.environment["WORKER_KEY"] ?? ""
      await process.say(Data("head \(key) tail".utf8), on: .stderr)
      return .exited(0)
    }
    let launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials(["WORKER_KEY": "credential-abcdefghijklmnop"]),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
    let request = LaunchStage().request()
    #expect(try await launcher.launch(
      request,
      as: "c",
    ).settled().state == .succeeded)
    for stream in WorkerStream.allCases {
      let kept = try await output.read(
        stream,
        of: request.id,
      )
      #expect(kept.bytes == Data("head [cowork-redacted-credential] tail".utf8))
      #expect(kept.sealed)
    }
  }

  // @use-case:end workers.parity.credentials-are-redacted-before-retention#unit-tests.a-real-process-writes-only-redacted-bytes-to-durable-streams

  // @use-case:workers.parity.credentials-are-redacted-before-retention#unit-tests.both-cli-and-selected-provider-credentials-reach-the-capture
  @Test func `both CLI and selected provider credentials reach the capture`() async throws {
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "CLI_KEY")
    row.providers = ["provider"]
    let first = "credential-cli-abcdefghijk"
    let second = "credential-provider-abcdefghijk"
    let stage = LaunchStage(
      row: row,
      script: .init(stdout: Data((first + " " + second).utf8)),
      providers: ["provider": Provider(
        kind: .openAICompatible,
        baseURL: "https://example.invalid",
        credential: CredentialReference(variable: "PROVIDER_KEY"),
      )],
      shell: ["CLI_KEY": first, "PROVIDER_KEY": second],
    )
    _ = try await stage.launch(stage.request(provider: "provider")).settled()
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(
      "[cowork-redacted-credential] [cowork-redacted-credential]".utf8,
    ))
  }
  // @use-case:end workers.parity.credentials-are-redacted-before-retention#unit-tests.both-cli-and-selected-provider-credentials-reach-the-capture
}
