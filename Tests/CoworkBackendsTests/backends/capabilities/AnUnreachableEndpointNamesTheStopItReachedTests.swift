import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite(
  "backends.capabilities.an-unreachable-endpoint-names-the-stop-it-reached",
  .timeLimit(.minutes(1)),
)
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
  @Test func `a hanging row settles at the bound without holding the others up`() async throws {
    let gate = Suspension()
    let deadlines = ManualClock()
    let probe = probe(gate: gate)
    // Not `rows`: that is the name of the method called here, and a local of
    // the same name makes it a reference to itself. Swift 6.3 calls that
    // circular; a newer compiler quietly resolved it the other way.
    async let reaching = rows(probedBy: probe, within: .seconds(30), clock: deadlines)
    try #require(await probe.until { $0.requests.count == 3 })
    #expect(await probe.mostConcurrent == 3)
    // All three are held at once, each under its own bound.
    await deadlines.parked(atLeast: 3)
    await gate.release()
    // The hanging listener never answers; only its bound settles it. The bound
    // is capped at three seconds, so this turn passes it.
    deadlines.advance(by: .seconds(30))
    let settled = await reaching
    #expect(settled.count == 3)
    #expect(settled["hanging"]?.stop == .timeout)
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
  /// The bound each probe is listed under. Every dial here is turned by hand,
  /// so its length costs the suite nothing.
  static let bound = Duration.milliseconds(300)

  /// The hanging listener is let go by the probe's own dial, turned past the
  /// bound once all three have been asked; the listing's deadlines stay on a
  /// dial nobody turns, so no answer here is a deadline's.
  func threeEndpoints() async throws -> [String: EndpointObservation] {
    let dial = ManualClock()
    let probe = probe(clock: dial)
    async let observed = rows(probedBy: probe, within: Self.bound)
    try #require(await probe.until { $0.requests.count == 3 })
    await dial.advance(by: Self.bound, onceParked: 1)
    return await observed
  }

  func probe(
    gate: Suspension? = nil,
    clock: ManualClock = ManualClock(),
  ) -> MockEndpointProbe {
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
      clock: clock,
    )
  }

  func rows(
    probedBy probe: MockEndpointProbe,
    within bound: Duration,
    clock: ManualClock = ManualClock(),
  ) async -> [String: EndpointObservation] {
    await backendServices(
      programs: MockBackendProgram(),
      http: MockCatalogueHTTP(),
      probes: probe,
      files: MockProofFiles(),
      credentials: EnvironmentCredentials([:]),
      clock: clock,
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
