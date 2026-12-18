import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.catalogue.structured-listing-refuses-ambiguity")
struct StructuredListingRefusesAmbiguityTests {
  // @use-case:backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.malformed
  @Test(arguments: [
    #"{"data":[{}]}"#,
    #"{"data":[{"id":""}]}"#,
    #"{"data":[],"has_more":1}"#,
    #"{"data":[],"has_more":true,"has_\u006dore":false}"#,
    #"{"data":[{"id":"a","id":"b"}]}"#,
    #"{"data":[}"#,
  ]) func malformed(body: String) async throws {
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(status: 200, body: Data(body.utf8)) }
    let rows = try await BackendFixtures.service(http: http).models(
      BackendFixtures.provider(),
      backend: "p",
    )
    #expect(rows.first?.fault == .malformedBody)
  }

  // @use-case:end backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.malformed

  // @use-case:backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.pagination
  @Test func pagination() async throws {
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"data":[],"has_more":true}"#.utf8),
    ) }
    #expect(try await BackendFixtures.service(http: http).models(
      BackendFixtures.provider(),
      backend: "p",
    ).first?.fault == .incompleteListing)
    let runner = MockBackendProgram { _ in
      BackendFixtures.reply(#"{"result":{"data":[],"nextCursor":""}}"#)
    }
    #expect(try await BackendFixtures.service(programs: runner).models(BackendFixtures.config(
      cli: BackendFixtures.cli(source: .stdioJSONRPCModelList),
    ), backend: "c").first?
      .fault == .incompleteListing)
  }

  // @use-case:end backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.pagination

  // @use-case:backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.invalid-rpc
  @Test(arguments: [
    #"{"result":{"data":[{"id":"m","supportedReasoningEfforts":1}]}}"#,
    #"{"result":{"data":[{"id":"m","supportedReasoningEfforts":[{}]}]}}"#,
    #"{"result":{"data":[{"id":"m","defaultReasoningEffort":1}]}}"#,
    #"{"result":{"data":[],"nextCursor":false}}"#,
    #"{"result":{"data":[],"nextCursor":"x","nextCursor":null}}"#,
  ])
  func `invalid RPC`(body: String) async throws {
    let runner = MockBackendProgram { _ in BackendFixtures.reply(body) }
    let rows = try await BackendFixtures.service(programs: runner).models(BackendFixtures.config(
      cli: BackendFixtures.cli(source: .stdioJSONRPCModelList),
    ), backend: "c")
    #expect(rows.first?.fault == .malformedBody)
  }

  // @use-case:end backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.invalid-rpc

  // @use-case:backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.hostile-nesting
  @Test(.soak) func `hostile nesting`() async throws {
    let body = String(repeating: "[", count: 4000) + String(repeating: "]", count: 4000)
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(status: 200, body: Data(body.utf8)) }
    for _ in 0 ..< 100 {
      #expect(try await BackendFixtures.service(http: http).models(
        BackendFixtures.provider(),
        backend: "p",
      ).first?.fault == .malformedBody)
    }
  }
  // @use-case:end backends.catalogue.structured-listing-refuses-ambiguity#unit-tests.hostile-nesting
}
