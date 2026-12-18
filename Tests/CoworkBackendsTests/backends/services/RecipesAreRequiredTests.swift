import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.services.recipes-are-required")
struct RecipesAreRequiredTests {
  // @use-case:backends.services.recipes-are-required#unit-tests.no-side-effects
  @Test func `no side effects`() async throws {
    let runner = MockBackendProgram()
    let http = MockCatalogueHTTP()
    let service = BackendFixtures.service(programs: runner, http: http)
    await #expect(throws: BackendFailure.unknownBackend) {
      try await service.models(BackendFixtures.config(), backend: "missing")
    }
    await #expect(throws: BackendFailure.modelsUnavailable) {
      try await service.models(
        BackendFixtures.config(cli: BackendFixtures.cli(source: nil)),
        backend: "c",
      )
    }
    await #expect(throws: BackendFailure.modelsUnavailable) {
      try await service.models(BackendFixtures.provider(path: nil), backend: "p")
    }
    await #expect(throws: BackendFailure.proofUnavailable) {
      try await service.prove(BackendFixtures.provider(), backend: "p")
    }
    #expect(await runner.specs.isEmpty)
    #expect(await http.requests.isEmpty)
  }

  // @use-case:end backends.services.recipes-are-required#unit-tests.no-side-effects

  // @use-case:backends.services.recipes-are-required#unit-tests.all-rows-and-model-suffix
  @Test func `all rows and model suffix`() async throws {
    let configured = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: ["p": Provider(
        kind: .anthropic,
        baseURL: "https://example.invalid",
      )],
      clis: [
        "z": BackendFixtures.cli(source: nil),
        "a": BackendFixtures.cli(),
      ],
    )
    let service = BackendFixtures.service()
    let rows = try await service.models(configured, backend: nil)
    #expect(rows.map(\.backend) == [
      "a",
      "p",
      "z",
    ])
    #expect(rows.map(\.fault) == [
      nil,
      .modelsUnavailable,
      .modelsUnavailable,
    ])
    #expect(try await service.models(configured, backend: "a/p/model").first?.backend == "a")
    let empty = Configuration(schemaVersion: 1, general: General(attachment: .detached))
    #expect(try await service.models(empty, backend: nil).isEmpty)
    await #expect(throws: BackendFailure.unknownBackend) { try await service.prove(
      empty,
      backend: "",
    ) }
  }

  // @use-case:end backends.services.recipes-are-required#unit-tests.all-rows-and-model-suffix

  // @use-case:backends.services.recipes-are-required#unit-tests.repeated-refusals
  @Test(.soak) func `repeated refusals`() async throws {
    let programs = MockBackendProgram()
    let service = BackendFixtures.service(programs: programs)
    for _ in 0 ..< 100 {
      await #expect(throws: BackendFailure.modelsUnavailable) {
        try await service.models(
          BackendFixtures.config(cli: BackendFixtures.cli(source: nil)),
          backend: "c",
        )
      }
    }
    #expect(await programs.specs.isEmpty)
  }
  // @use-case:end backends.services.recipes-are-required#unit-tests.repeated-refusals
}
