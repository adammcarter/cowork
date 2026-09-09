//: @use-case:backends.catalogue.provider_listing_uses_declared_endpoint
import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.catalogue.provider_listing_uses_declared_endpoint")
struct ProviderListingUsesDeclaredEndpointTests {
  @Test func request() async throws {
    let http = FakeCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"data":[{"id":"p/東京"}]}"#.utf8),
    ) }
    let rows = try await BackendFixtures.service(
      http: http,
      credentials: EnvironmentCredentials(["KEY": "secret"]),
    ).models(
      BackendFixtures.provider(credential: CredentialReference(variable: "KEY")), backend: "p",
    )
    #expect(rows.first?.models.first?.id == "p/東京")
    let request = try #require(await http.requests.first)
    #expect(request.url?.absoluteString == "https://example.invalid/v1/models")
    #expect(request.httpMethod == "GET")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
  }

  @Test(arguments: [
    301,
    401,
    500,
  ]) func status(code: Int) async throws {
    let http = FakeCatalogueHTTP { _ in
      CatalogueHTTPReply(status: code, body: Data("secret".utf8))
    }
    let rows = try await BackendFixtures.service(http: http).models(
      BackendFixtures.provider(),
      backend: "p",
    )
    #expect(rows.first?.fault == .httpError)
  }

  @Test func `transport failure and empty`() async throws {
    let http = FakeCatalogueHTTP { _ in throw URLError(.cannotConnectToHost) }
    #expect(try await BackendFixtures.service(http: http).models(
      BackendFixtures.provider(),
      backend: "p",
    ).first?.fault == .noAnswer)
    #expect(try await BackendFixtures.service().models(BackendFixtures.provider(), backend: "p")
      .first?.models.isEmpty == true)
  }

  @Test(.soak) func `concurrent HTTP`() async throws {
    let http = FakeCatalogueHTTP()
    let service = BackendFixtures.service(http: http)
    try await withThrowingTaskGroup(of: Bool.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { try await service.models(
          BackendFixtures.provider(),
          backend: "p",
        ).first?.fault == nil }
      }
      for try await success in group {
        #expect(success)
      }
    }
    #expect(await http.requests.count == 100)
  }
}

//: @use-case:end backends.catalogue.provider_listing_uses_declared_endpoint
