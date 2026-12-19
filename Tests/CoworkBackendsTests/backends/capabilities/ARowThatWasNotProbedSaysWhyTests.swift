import CoworkBackends
import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport

@Suite("backends.capabilities.a-row-that-was-not-probed-says-why")
struct ARowThatWasNotProbedSaysWhyTests {
  // @use-case:backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-credential-that-resolves-to-nothing-is-not-probed-and-names-its-reference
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

  // @use-case:end backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-credential-that-resolves-to-nothing-is-not-probed-and-names-its-reference

  // @use-case:backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-row-with-no-models-path-is-not-probed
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

  // @use-case:end backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-row-with-no-models-path-is-not-probed

  // @use-case:backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-not-probed-row-carries-no-basis-status-or-observation-time
  @Test func `a not-probed row carries no basis, status or observation time`() async throws {
    for observed in try await both() {
      #expect(observed.basis == nil)
      #expect(observed.status == nil)
      #expect(observed.observedAt == nil)
    }
  }

  // @use-case:end backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-not-probed-row-carries-no-basis-status-or-observation-time

  // @use-case:backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-reachable-listener-beside-a-stopped-row-is-still-not-contacted-for-it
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

  // @use-case:end backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-reachable-listener-beside-a-stopped-row-is-still-not-contacted-for-it

  // @use-case:backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-stopped-row-still-shows-its-endpoint-as-scheme-and-host-only
  @Test func `a stopped row still shows its endpoint as scheme and host only`() async throws {
    for observed in try await both() {
      #expect(observed.endpoint?.contains("/v1") == false)
      #expect(observed.endpoint?.hasPrefix("https://") == true)
    }
  }
  // @use-case:end backends.capabilities.a-row-that-was-not-probed-says-why#unit-tests.a-stopped-row-still-shows-its-endpoint-as-scheme-and-host-only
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
