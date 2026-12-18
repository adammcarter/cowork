import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached")
struct AnUnreachableEndpointNamesTheStopItReachedTests {
  // @use-case:backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.no-answer-is-unreachable-with-exactly-one-named-stop
  @Test(arguments: EndpointStop.transportStops)
  func `no answer is unreachable, with exactly one named stop`(
    stop: EndpointStop,
  ) async throws {
    let probe = MockEndpointProbe(fallback: .stopped(stop))
    let rows = await BackendFixtures.service(probes: probe).reachability(
      BackendFixtures.endpoints(["p": BackendFixtures.endpoint(host: "one.invalid")]),
      endpoints: ["p"],
    )
    let observed = try #require(rows["p"])
    #expect(observed.reachability == .unreachable)
    #expect(observed.stop == stop)
    #expect(observed.status == nil)
    #expect(observed.basis == "live_probe")
    #expect(observed.observedAt != nil)
  }

  // @use-case:end backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.no-answer-is-unreachable-with-exactly-one-named-stop

  // @use-case:backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.a-refused-port-and-a-hanging-listener-stay-distinct
  @Test func `a refused port and a hanging listener stay distinct`() async throws {
    let rows = try await threeEndpoints()
    #expect(rows["answering"]?.reachability == .reachable)
    #expect(rows["refused"]?.stop == .connectionRefused)
    #expect(rows["hanging"]?.stop == .timeout)
    #expect(rows["refused"]?.basis == "live_probe")
    #expect(rows["hanging"]?.basis == "live_probe")
    #expect(rows["hanging"]?.observedAt != nil)
  }

  // @use-case:end backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.a-refused-port-and-a-hanging-listener-stay-distinct

  // @use-case:backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.a-hanging-row-settles-at-the-bound-without-holding-the-others-up
  @Test func `a hanging row settles at the bound without holding the others up`() async {
    let gate = Suspension()
    let probe = probe(gate: gate)
    let reaching = Task { await rows(probedBy: probe, within: .seconds(30)) }
    #expect(await eventually(within: .seconds(30)) { await probe.requests.count == 3 })
    #expect(await probe.mostConcurrent == 3)
    await gate.release()
    // Not `rows`: that is the name of the method the task above calls, and a
    // local of the same name makes it a reference to itself. Swift 6.3 calls
    // that circular; a newer compiler quietly resolved it the other way.
    let settled = await reaching.value
    #expect(settled.count == 3)
  }

  // @use-case:end backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.a-hanging-row-settles-at-the-bound-without-holding-the-others-up

  // @use-case:backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.every-fault-word-is-one-of-the-five-transport-stops
  @Test func `every fault word is one of the five transport stops`() async throws {
    let rows = try await threeEndpoints()
    let faults = rows.values.compactMap(\.stop)
    #expect(faults.allSatisfy { EndpointStop.transportStops.contains($0) })
  }
  // @use-case:end backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached#unit-tests.every-fault-word-is-one-of-the-five-transport-stops
}

private extension AnUnreachableEndpointNamesTheStopItReachedTests {
  /// Short enough that the whole suite stays a unit test, long enough that a
  /// serial implementation would visibly exceed two of them.
  static let bound = Duration.milliseconds(300)

  func threeEndpoints() async throws -> [String: EndpointObservation] {
    await rows(probedBy: probe(), within: Self.bound)
  }

  func probe(gate: Suspension? = nil) -> MockEndpointProbe {
    MockEndpointProbe(
      answers: [
        "answering.invalid": .answered(status: 200),
        "refused.invalid": .stopped(.connectionRefused),
      ],
      fallback: .stopped(.timeout),
      // Longer than the bound: the fake stops at whichever is smaller, which is
      // what a listener accepting and never answering feels like.
      delay: ["hanging.invalid": .seconds(30)],
      gate: gate,
    )
  }

  func rows(
    probedBy probe: MockEndpointProbe,
    within bound: Duration,
  ) async -> [String: EndpointObservation] {
    await BackendFixtures.service(
      probes: probe,
      bounds: BackendBounds(probeTime: bound),
    ).reachability(
      BackendFixtures.endpoints([
        "answering": BackendFixtures.endpoint(host: "answering.invalid"),
        "refused": BackendFixtures.endpoint(host: "refused.invalid"),
        "hanging": BackendFixtures.endpoint(host: "hanging.invalid"),
      ]),
      endpoints: ["answering", "refused", "hanging"],
    )
  }
}
