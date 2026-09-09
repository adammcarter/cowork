//: @use-case:backends.capabilities.an_unreachable_endpoint_names_the_stop_it_reached
import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.capabilities.an_unreachable_endpoint_names_the_stop_it_reached")
struct AnUnreachableEndpointNamesTheStopItReachedTests {
  @Test(arguments: EndpointStop.transportStops)
  func `no answer is unreachable, with exactly one named stop`(
    stop: EndpointStop,
  ) async throws {
    let probe = FakeEndpointProbe(fallback: .stopped(stop))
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

  @Test func `a refused port and a hanging listener stay distinct`() async throws {
    let rows = try await threeEndpoints()
    #expect(rows["answering"]?.reachability == .reachable)
    #expect(rows["refused"]?.stop == .connectionRefused)
    #expect(rows["hanging"]?.stop == .timeout)
    #expect(rows["refused"]?.basis == "live_probe")
    #expect(rows["hanging"]?.basis == "live_probe")
    #expect(rows["hanging"]?.observedAt != nil)
  }

  @Test func `a hanging row settles at the bound without holding the others up`() async throws {
    let started = ContinuousClock().now
    let rows = try await threeEndpoints()
    let spent = ContinuousClock().now - started
    #expect(rows.count == 3)
    // Concurrent, so the cost is ONE bound and change rather than three. Two
    // bounds is the generous ceiling that still fails a serial implementation.
    #expect(spent < Self.bound * 2)
  }

  @Test func `every fault word is one of the five transport stops`() async throws {
    let rows = try await threeEndpoints()
    let faults = rows.values.compactMap(\.stop)
    #expect(faults.allSatisfy { EndpointStop.transportStops.contains($0) })
  }
}

private extension AnUnreachableEndpointNamesTheStopItReachedTests {
  /// Short enough that the whole suite stays a unit test, long enough that a
  /// serial implementation would visibly exceed two of them.
  static let bound = Duration.milliseconds(300)

  func threeEndpoints() async throws -> [String: EndpointObservation] {
    let probe = FakeEndpointProbe(
      answers: [
        "answering.invalid": .answered(status: 200),
        "refused.invalid": .stopped(.connectionRefused),
      ],
      fallback: .stopped(.timeout),
      // Longer than the bound: the fake stops at whichever is smaller, which is
      // what a listener accepting and never answering feels like.
      delay: ["hanging.invalid": .seconds(30)],
    )
    return await BackendFixtures.service(
      probes: probe,
      bounds: BackendBounds(probeTime: Self.bound),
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

//: @use-case:end backends.capabilities.an_unreachable_endpoint_names_the_stop_it_reached
