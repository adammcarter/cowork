import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation")
struct AnEndpointRowCarriesALiveReachabilityObservationTests {
  // @use-case:backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.any-answer-at-all-is-reachable-and-the-status-is-carried-verbatim
  @Test(arguments: [200, 401, 302, 500])
  func `any answer at all is reachable, and the status is carried verbatim`(
    status: Int,
  ) async {
    let observed = await observe(status: status)
    #expect(observed.reachability == .reachable)
    #expect(observed.status == status)
    #expect(observed.stop == nil)
  }

  // @use-case:end backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.any-answer-at-all-is-reachable-and-the-status-is-carried-verbatim

  // @use-case:backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.a-reached-row-carries-live-probe-basis-and-a-parseable-utc-time
  @Test func `a reached row carries live-probe basis and a parseable UTC time`() async throws {
    let before = Date()
    let observed = await observe(status: 200)
    let observedAt = try #require(observed.observedAt)
    #expect(observed.basis == "live_probe")
    #expect(observedAt >= before)
    #expect(observedAt <= Date())
    let stamp = ISO8601DateFormatter().string(from: observedAt)
    #expect(ISO8601DateFormatter().date(from: stamp) != nil)
  }

  // @use-case:end backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.a-reached-row-carries-live-probe-basis-and-a-parseable-utc-time

  // @use-case:backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.the-probe-is-one-get-to-the-models-path-with-no-body
  @Test func `the probe is one GET to the models path, with no body`() async throws {
    let probe = MockEndpointProbe()
    _ = await service(probe).reachability(
      BackendFixtures.endpoints(["p": BackendFixtures.endpoint(host: "one.invalid")]),
      endpoints: ["p"],
    )
    let requests = await probe.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.httpMethod == "GET")
    #expect(request.httpBody == nil)
    #expect(request.url?.path == "/v1/models")
  }

  // @use-case:end backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.the-probe-is-one-get-to-the-models-path-with-no-body

  // @use-case:backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.a-bearer-header-appears-only-where-the-row-declares-a-credential
  @Test(arguments: [true, false])
  func `a Bearer header appears only where the row declares a credential`(
    declared: Bool,
  ) async {
    let probe = MockEndpointProbe()
    let row = BackendFixtures.endpoint(
      host: "one.invalid",
      credential: declared ? CredentialReference(variable: "KEY") : nil,
    )
    _ = await service(probe, credentials: ["KEY": "s3cret"]).reachability(
      BackendFixtures.endpoints(["p": row]),
      endpoints: ["p"],
    )
    let headers = await probe.requests.first?.allHTTPHeaderFields ?? [:]
    #expect(headers["Authorization"] == (declared ? "Bearer s3cret" : nil))
  }

  // @use-case:end backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.a-bearer-header-appears-only-where-the-row-declares-a-credential

  // @use-case:backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.the-observation-is-fresh-on-every-call-and-never-served-twice
  @Test func `the observation is fresh on every call and never served twice`() async {
    let probe = MockEndpointProbe(answers: ["one.invalid": .answered(status: 200)])
    let backend = service(probe)
    let snapshot = BackendFixtures.endpoints(["p": BackendFixtures.endpoint(host: "one.invalid")])
    let first = await backend.reachability(snapshot, endpoints: ["p"])["p"]
    await probe.answer("one.invalid", with: .stopped(.connectionRefused))
    let second = await backend.reachability(snapshot, endpoints: ["p"])["p"]
    #expect(first?.reachability == .reachable)
    #expect(second?.reachability == .unreachable)
    #expect(await probe.requests.count == 2)
  }
  // @use-case:end backends.capabilities.an-endpoint-row-carries-a-live-reachability-observation#unit-tests.the-observation-is-fresh-on-every-call-and-never-served-twice
}

private extension AnEndpointRowCarriesALiveReachabilityObservationTests {
  func service(
    _ probe: MockEndpointProbe,
    credentials: [String: String] = [:],
  ) -> any BackendServing {
    BackendFixtures.service(probes: probe, credentials: EnvironmentCredentials(credentials))
  }

  func observe(status: Int) async -> EndpointObservation {
    let probe = MockEndpointProbe(fallback: .answered(status: status))
    let rows = await service(probe).reachability(
      BackendFixtures.endpoints(["p": BackendFixtures.endpoint(host: "one.invalid")]),
      endpoints: ["p"],
    )
    return rows["p"] ?? EndpointObservation(reachability: .notProbed)
  }
}
