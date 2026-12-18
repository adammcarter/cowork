import CoworkBackends
import CoworkConfig
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.proof.a-reader-refused-row-is-not-attempted")
struct AReaderRefusedRowIsNotAttemptedTests {
  // @use-case:backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.a-row-the-configuration-will-not-admit-is-not-attempted
  @Test func `a row the configuration will not admit is not attempted`() async throws {
    let attempted = try await prove("c/not-granted")
    let (proof, runner, files) = (attempted.proof, attempted.runner, attempted.files)
    #expect(proof.hands == "not_attempted")
    #expect(proof.basis == "configuration_rejected")
    #expect(proof.attempts.isEmpty)
    #expect(!proof.proven)
    #expect(await runner.specs.isEmpty)
    #expect(await files.made.isEmpty)
  }

  // @use-case:end backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.a-row-the-configuration-will-not-admit-is-not-attempted

  // @use-case:backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.an-admitted-row-is-attempted-so-the-refusal-is-about-admission
  @Test func `an admitted row is attempted, so the refusal is about admission`() async throws {
    let attempted = try await prove("c/allowed")
    let (proof, runner) = (attempted.proof, attempted.runner)
    #expect(proof.hands != "not_attempted")
    #expect(proof.basis != "configuration_rejected")
    #expect(await !runner.specs.isEmpty)
  }

  // @use-case:end backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.an-admitted-row-is-attempted-so-the-refusal-is-about-admission

  // @use-case:backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.nothing-is-attempted-for-an-empty-model-suffix-either
  @Test func `nothing is attempted for an empty model suffix either`() async throws {
    let attempted = try await prove("c/")
    let (proof, runner, files) = (attempted.proof, attempted.runner, attempted.files)
    #expect(proof.hands == "not_attempted")
    #expect(proof.attempts.isEmpty)
    #expect(await runner.specs.isEmpty)
    #expect(await files.made.isEmpty)
  }

  // @use-case:end backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.nothing-is-attempted-for-an-empty-model-suffix-either

  // @use-case:backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.a-name-the-snapshot-does-not-hold-is-refused-rather-than-described
  @Test func `a name the snapshot does not hold is refused rather than described`() async throws {
    await #expect(throws: BackendFailure.unknownBackend) {
      _ = try await BackendFixtures.service().prove(Self.snapshot(), backend: "nowhere")
    }
  }
  // @use-case:end backends.proof.a-reader-refused-row-is-not-attempted#unit-tests.a-name-the-snapshot-does-not-hold-is-refused-rather-than-described
}

private extension AReaderRefusedRowIsNotAttemptedTests {
  /// A snapshot whose profile grants exactly one model of the row, so `c/allowed`
  /// resolves and `c/not-granted` is refused by the reader rather than by a
  /// missing name.
  static func snapshot() -> any ConfigurationDescribing {
    var cli = BackendFixtures.cli()
    cli.modelArgs = ["--model", "{model}"]
    let base = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["c": cli],
      profiles: ["safe": Profile(cliModels: ["c": ["allowed"]])],
    )
    return (try? ProjectSelection().apply(
      ["profiles": .array([.string("safe")])], to: base,
    )) ?? base
  }

  /// The answer and the two things that record whether anything happened.
  struct Attempted {
    let proof: CapabilityProof
    let runner: MockBackendProgram
    let files: MockProofFiles
  }

  func prove(_ backend: String) async throws -> Attempted {
    let files = MockProofFiles()
    let runner = MockBackendProgram { _ in BackendFixtures.reply("", ending: "exit:1") }
    let proof = try await BackendFixtures.service(programs: runner, files: files)
      .prove(Self.snapshot(), backend: backend)
    return Attempted(proof: proof, runner: runner, files: files)
  }
}
