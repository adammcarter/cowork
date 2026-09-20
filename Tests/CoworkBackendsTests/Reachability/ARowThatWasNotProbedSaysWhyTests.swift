//: @use-case:backends.capabilities.a_row_that_was_not_probed_says_why
import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.capabilities.a_row_that_was_not_probed_says_why")
struct ARowThatWasNotProbedSaysWhyTests {
  @Test func `a credential that resolves to nothing is not probed, and names its reference`()
    async throws
  {
    let probe = MockEndpointProbe()
    let rows = await BackendFixtures.service(
      probes: probe,
      credentials: EnvironmentCredentials([:]),
    )
    .reachability(
      BackendFixtures.endpoints(["p": BackendFixtures.endpoint(
        host: "one.invalid",
        credential: CredentialReference(variable: "MISSING_KEY"),
      )]),
      endpoints: ["p"],
    )
    let observed = try #require(rows["p"])
    #expect(observed.reachability == .notProbed)
    #expect(observed.stop == .credentialMissing)
    #expect(observed.credentialReference == "env:MISSING_KEY")
    #expect(await probe.requests.isEmpty)
  }

  @Test func `a row with no models path is not probed`() async throws {
    let probe = MockEndpointProbe()
    let rows = await BackendFixtures.service(probes: probe).reachability(
      BackendFixtures.endpoints(["p": BackendFixtures.endpoint(host: "one.invalid", path: nil)]),
      endpoints: ["p"],
    )
    let observed = try #require(rows["p"])
    #expect(observed.reachability == .notProbed)
    #expect(observed.stop == .noModelsPath)
    #expect(await probe.requests.isEmpty)
  }

  @Test func `a not-probed row carries no basis, status or observation time`() async throws {
    for observed in try await both() {
      #expect(observed.basis == nil)
      #expect(observed.status == nil)
      #expect(observed.observedAt == nil)
    }
  }

  @Test func `a reachable listener beside a stopped row is still not contacted for it`()
    async
  {
    let probe = MockEndpointProbe(fallback: .answered(status: 200))
    let rows = await BackendFixtures.service(
      probes: probe,
      credentials: EnvironmentCredentials([:]),
    )
    .reachability(
      BackendFixtures.endpoints([
        "live": BackendFixtures.endpoint(host: "live.invalid"),
        "keyless": BackendFixtures.endpoint(
          host: "keyless.invalid",
          credential: CredentialReference(variable: "MISSING_KEY"),
        ),
        "pathless": BackendFixtures.endpoint(host: "pathless.invalid", path: nil),
      ]),
      endpoints: ["live", "keyless", "pathless"],
    )
    #expect(rows["live"]?.reachability == .reachable)
    #expect(rows["keyless"]?.reachability == .notProbed)
    #expect(rows["pathless"]?.reachability == .notProbed)
    let hosts = await probe.requests.compactMap(\.url?.host)
    #expect(hosts == ["live.invalid"])
  }

  @Test func `a stopped row still shows its endpoint as scheme and host only`() async throws {
    for observed in try await both() {
      #expect(observed.endpoint?.contains("/v1") == false)
      #expect(observed.endpoint?.hasPrefix("https://") == true)
    }
  }
}

private extension ARowThatWasNotProbedSaysWhyTests {
  func both() async throws -> [EndpointObservation] {
    let rows = await BackendFixtures.service(credentials: EnvironmentCredentials([:]))
      .reachability(
        BackendFixtures.endpoints([
          "keyless": BackendFixtures.endpoint(
            host: "keyless.invalid",
            credential: CredentialReference(variable: "MISSING_KEY"),
          ),
          "pathless": BackendFixtures.endpoint(host: "pathless.invalid", path: nil),
        ]),
        endpoints: ["keyless", "pathless"],
      )
    return try [#require(rows["keyless"]), #require(rows["pathless"])]
  }
}

//: @use-case:end backends.capabilities.a_row_that_was_not_probed_says_why
