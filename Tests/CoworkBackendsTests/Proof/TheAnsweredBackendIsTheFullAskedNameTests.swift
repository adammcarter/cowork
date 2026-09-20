//: @use-case:backends.proof.the_answered_backend_is_the_full_asked_name
import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.proof.the_answered_backend_is_the_full_asked_name")
struct TheAnsweredBackendIsTheFullAskedNameTests {
  @Test(arguments: ["c/opus", "c/some/deep/model", "c"])
  func `the answer echoes the whole name that was asked`(asked: String) async throws {
    #expect(try await prove(asked).backend == asked)
  }

  @Test func `a model-bearing ask is never answered with the bare row`() async throws {
    let proof = try await prove("c/opus")
    #expect(proof.backend != "c")
    #expect(proof.backend.hasSuffix("/opus"))
  }

  @Test func `a row nothing ran for still answers about the name that was asked`() async throws {
    var cli = BackendFixtures.cli()
    cli.modelArgs = ["--model", "{model}"]
    let base = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["c": cli],
      profiles: ["safe": Profile(cliModels: ["c": ["allowed"]])],
    )
    let selected = try ProjectSelection().apply(
      ["profiles": .array([.string("safe")])], to: base,
    )
    let proof = try await BackendFixtures.service().prove(selected, backend: "c/not-granted")
    #expect(proof.hands == "not_attempted")
    // Nothing ran, and the answer STILL names the question. An answer that fell
    // back to the bare row here would say the row was not attempted, which is a
    // different and untrue claim.
    #expect(proof.backend == "c/not-granted")
  }
}

private extension TheAnsweredBackendIsTheFullAskedNameTests {
  func prove(_ backend: String) async throws -> CapabilityProof {
    var cli = BackendFixtures.cli()
    cli.modelArgs = ["--model", "{model}"]
    let files = MockProofFiles()
    let runner = MockBackendProgram { spec in
      await files.write(task: spec.arguments.last ?? "")
      return BackendFixtures.reply("")
    }
    return try await BackendFixtures.service(programs: runner, files: files).prove(
      BackendFixtures.config(cli: cli), backend: backend,
    )
  }
}

//: @use-case:end backends.proof.the_answered_backend_is_the_full_asked_name
