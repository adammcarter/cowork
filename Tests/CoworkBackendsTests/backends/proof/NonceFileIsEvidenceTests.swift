import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.proof.nonce-file-is-evidence", .timeLimit(.minutes(1)))
struct NonceFileIsEvidenceTests {
  // @use-case:backends.proof.nonce-file-is-evidence#unit-tests.file
  @Test(arguments: [
    true,
    false,
  ]) func file(correct: Bool) async throws {
    let files = MockProofFiles()
    let runner = MockBackendProgram { spec in
      await files.write(task: spec.arguments.last ?? "", correct: correct)
      return BackendFixtures.reply("", ending: "exit:9")
    }
    let proof = try await BackendFixtures.service(programs: runner, files: files).prove(
      BackendFixtures.config(), backend: "c",
    )
    #expect(proof.proven == correct)
    #expect(proof.attempts.count == (correct ? 1 : 2))
    #expect(proof.attempts.first?.outcome == (correct ? "proof" : "wrong_content"))
    #expect(await files.made == files.removed)
  }

  // @use-case:end backends.proof.nonce-file-is-evidence#unit-tests.file

  // @use-case:backends.proof.nonce-file-is-evidence#unit-tests.stdout-is-not-proof
  @Test func `stdout is not proof`() async throws {
    let proof = try await BackendFixtures.service(programs: MockBackendProgram { spec in
      BackendFixtures.reply(spec.arguments.last ?? "")
    }).prove(BackendFixtures.config(), backend: "c")
    #expect(!proof.proven)
    #expect(proof.attempts.map(\.outcome) == [
      "no_file",
      "no_file",
    ])
  }

  // @use-case:end backends.proof.nonce-file-is-evidence#unit-tests.stdout-is-not-proof

  // @use-case:backends.proof.nonce-file-is-evidence#unit-tests.model-and-stdin
  @Test func `model and stdin`() async throws {
    var cli = BackendFixtures.cli()
    cli.args = []
    cli.modelArgs = [
      "--model",
      "{model}",
    ]
    cli.taskDelivery = .stdinRaw
    let files = MockProofFiles()
    let runner = MockBackendProgram { spec in
      #expect(spec.arguments == [
        "--model",
        "p/model",
      ])
      await files.write(task: String(decoding: spec.stdin ?? Data(), as: UTF8.self))
      return BackendFixtures.reply("")
    }
    #expect(try await BackendFixtures.service(programs: runner, files: files).prove(
      BackendFixtures.config(cli: cli), backend: "c/p/model",
    ).proven)
  }

  // @use-case:end backends.proof.nonce-file-is-evidence#unit-tests.model-and-stdin

  // @use-case:backends.proof.nonce-file-is-evidence#unit-tests.real-writer
  @Test func `real writer`() async throws {
    var cli = BackendFixtures.cli()
    cli.args = []
    cli.taskDelivery = .stdinRaw
    // The worker writes the nonce it was handed into the file it was handed,
    // inside the real proof workspace; only the program itself is scripted.
    let writer = MockBackendProgram { spec in
      let lines = String(decoding: spec.stdin ?? Data(), as: UTF8.self)
        .components(separatedBy: "\n")
      let file = try #require(lines.first { $0.hasPrefix("hands-file: ") }).dropFirst(12)
      let nonce = try #require(lines.first { $0.hasPrefix("hands-nonce: ") }).dropFirst(13)
      try Data((nonce + "\n").utf8).write(to: URL(filePath: String(file)))
      return BackendFixtures.reply("")
    }
    let service = backendServices(
      programs: writer,
      credentials: EnvironmentCredentials([:]),
      clock: ManualClock(),
    )
    let proof = try await service.prove(BackendFixtures.config(cli: cli), backend: "c")
    #expect(proof.proven)
    #expect(proof.attempts.count == 1)
    #expect(proof.attempts.first?.ending == "exit:0")
  }

  // @use-case:end backends.proof.nonce-file-is-evidence#unit-tests.real-writer

  // @use-case:backends.proof.nonce-file-is-evidence#unit-tests.json-stdin
  @Test func `json stdin`() async throws {
    var cli = BackendFixtures.cli()
    cli.args = []
    cli.taskDelivery = .stdinJSONStreamUser
    let files = MockProofFiles()
    let programs = MockBackendProgram { spec in
      let object = try JSONDecoder().decode(JSON.self, from: spec.stdin ?? Data())
      #expect(object["type"].string == "user")
      await files.write(task: object["message"]["content"].string ?? "")
      return BackendFixtures.reply("")
    }
    #expect(try await BackendFixtures.service(programs: programs, files: files).prove(
      BackendFixtures.config(cli: cli), backend: "c",
    ).proven)
  }

  // @use-case:end backends.proof.nonce-file-is-evidence#unit-tests.json-stdin

  // @use-case:backends.proof.nonce-file-is-evidence#unit-tests.unique-nonces
  @Test(.soak) func `unique nonces`() async throws {
    let programs = MockBackendProgram()
    let service = BackendFixtures.service(programs: programs)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 40 {
        group.addTask { _ = try await service.prove(
          BackendFixtures.config(),
          backend: "c",
        ) }
      }
      try await group.waitForAll()
    }
    let tasks = await programs.specs.compactMap(\.arguments.last)
    let nonces = tasks
      .compactMap { $0.components(separatedBy: "\n").first { $0.hasPrefix("hands-nonce:") } }
    #expect(Set(nonces).count == 80)
  }
  // @use-case:end backends.proof.nonce-file-is-evidence#unit-tests.unique-nonces
}
