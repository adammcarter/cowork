import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.catalogue.printed-listing-preserves-transcript")
struct PrintedListingPreservesTranscriptTests {
  // @use-case:backends.catalogue.printed-listing-preserves-transcript#unit-tests.exact
  @Test(arguments: [
    "",
    "a\n\n東京/model\n",
    "  * model (default)\n",
  ]) func exact(text: String) async throws {
    let runner = MockBackendProgram { _ in BackendFixtures.reply(text) }
    let rows = try await BackendFixtures.service(programs: runner).models(
      BackendFixtures.config(),
      backend: "c",
    )
    var expected = text.isEmpty ? [] : text.components(separatedBy: "\n")
    if expected.last?.isEmpty == true {
      expected.removeLast()
    }
    #expect(rows.first?.transcript == expected)
    #expect(rows.first?.models.isEmpty == true)
    let spec = try #require(await runner.specs.first)
    #expect(spec.arguments == ["--models"])
    #expect(spec.stdin == nil)
    #expect(spec.workingDirectory == nil)
  }

  // @use-case:end backends.catalogue.printed-listing-preserves-transcript#unit-tests.exact

  // @use-case:backends.catalogue.printed-listing-preserves-transcript#unit-tests.invalid-utf-8
  @Test func `invalid UTF 8`() async throws {
    let runner = MockBackendProgram { _ in BackendProgramResult(
      output: Data([255]),
      ending: "exit:0",
    ) }
    let rows = try await BackendFixtures.service(programs: runner).models(
      BackendFixtures.config(),
      backend: "c",
    )
    #expect(rows.first?.fault == .malformedBody)
  }

  // @use-case:end backends.catalogue.printed-listing-preserves-transcript#unit-tests.invalid-utf-8

  // @use-case:backends.catalogue.printed-listing-preserves-transcript#unit-tests.failed-exit
  @Test func `failed exit`() async throws {
    let runner = MockBackendProgram { _ in
      BackendFixtures.reply("pretend-model", ending: "exit:7")
    }
    let rows = try await BackendFixtures.service(programs: runner).models(
      BackendFixtures.config(),
      backend: "c",
    )
    #expect(rows.first?.fault == .commandFailed)
  }

  // @use-case:end backends.catalogue.printed-listing-preserves-transcript#unit-tests.failed-exit

  // @use-case:backends.catalogue.printed-listing-preserves-transcript#unit-tests.concurrent-transcripts
  @Test(.soak) func `concurrent transcripts`() async throws {
    try await withThrowingTaskGroup(of: Bool.self) { group in
      for index in 0 ..< 100 {
        group.addTask {
          let text = "model-\(index)"
          let programs = MockBackendProgram { _ in BackendFixtures.reply(text) }
          return try await BackendFixtures.service(programs: programs).models(
            BackendFixtures.config(), backend: "c",
          ).first?.transcript == [text]
        }
      }
      for try await success in group {
        #expect(success)
      }
    }
  }
  // @use-case:end backends.catalogue.printed-listing-preserves-transcript#unit-tests.concurrent-transcripts
}
