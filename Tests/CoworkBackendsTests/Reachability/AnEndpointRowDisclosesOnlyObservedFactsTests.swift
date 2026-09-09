//: @use-case:backends.capabilities.an_endpoint_row_discloses_only_observed_facts
import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.capabilities.an_endpoint_row_discloses_only_observed_facts")
struct AnEndpointRowDisclosesOnlyObservedFactsTests {
  @Test func `a redirect is carried verbatim and its Location host is not contacted`()
    async throws
  {
    let probe = FakeEndpointProbe(answers: ["hostile.invalid": .answered(status: 302)])
    let observed = try #require(await rows(probe)["p"])
    #expect(observed.reachability == .reachable)
    #expect(observed.status == 302)
    let hosts = await probe.requests.compactMap(\.url?.host)
    #expect(hosts == ["hostile.invalid"])
  }

  @Test func `the endpoint is scheme, host and port and nothing else the URL carried`()
    async throws
  {
    let observed = try #require(await rows(FakeEndpointProbe())["p"])
    let endpoint = try #require(observed.endpoint)
    #expect(endpoint == "https://hostile.invalid")
    for leaked in ["/v1", "?", "#", "token", "leaked"] {
      #expect(!endpoint.contains(leaked))
    }
  }

  @Test(arguments: [
    ("https://host.invalid/v1?key=abc#frag", "https://host.invalid"),
    ("http://host.invalid:8080/deep/path", "http://host.invalid:8080"),
    ("https://host.invalid", "https://host.invalid"),
  ])
  func `only the authority survives display`(url: String, shown: String) {
    #expect(EndpointDisplay.of(url) == shown)
  }

  @Test func `nothing the endpoint wrote, and no credential, reaches the observation`()
    async throws
  {
    let probe = FakeEndpointProbe(answers: ["hostile.invalid": .answered(status: 401)])
    let observed = try #require(await rows(probe, credential: "s3cret-value")["p"])
    let encoded = try String(
      data: JSONEncoder().encode(observed), encoding: .utf8,
    ) ?? ""
    for leaked in ["s3cret-value", "Bearer", "Unauthorized", "Location", "body"] {
      #expect(!encoded.contains(leaked))
    }
    #expect(observed.credentialReference == nil)
  }
}

private extension AnEndpointRowDisclosesOnlyObservedFactsTests {
  /// A URL with everything a hostile configuration puts in one: a path, a query
  /// carrying a secret-shaped value, and a fragment.
  func rows(
    _ probe: FakeEndpointProbe,
    credential: String = "s3cret-value",
  ) async -> [String: EndpointObservation] {
    let row = Provider(
      kind: .openAICompatible,
      baseURL: "https://hostile.invalid/v1?token=leaked",
      modelsPath: "/models",
      credential: CredentialReference(variable: "KEY"),
    )
    return await BackendFixtures.service(
      probes: probe,
      credentials: EnvironmentCredentials(["KEY": credential]),
    ).reachability(BackendFixtures.endpoints(["p": row]), endpoints: ["p"])
  }
}

//: @use-case:end backends.capabilities.an_endpoint_row_discloses_only_observed_facts
