import CoworkBackends
import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.capabilities.a-probe-never-re-decides-admission")
struct AProbeNeverReDecidesAdmissionTests {
  // @use-case:backends.capabilities.a-probe-never-re-decides-admission#unit-tests.reachability-moves-between-two-calls-proving-a-fresh-probe
  @Test func `reachability moves between two calls, proving a fresh probe`() async throws {
    let seen = try await twoObservations()
    let (first, second) = (seen.first, seen.second)
    #expect(first.reachability == "reachable")
    #expect(second.reachability == "unreachable")
    #expect(second.reachabilityFault == EndpointStop.connectionRefused.rawValue)
  }

  // @use-case:end backends.capabilities.a-probe-never-re-decides-admission#unit-tests.reachability-moves-between-two-calls-proving-a-fresh-probe

  // @use-case:backends.capabilities.a-probe-never-re-decides-admission#unit-tests.admission-and-snapshot-identity-do-not-move-with-it
  @Test func `admission and snapshot identity do not move with it`() async throws {
    let seen = try await twoObservations()
    let (first, second) = (seen.first, seen.second)
    #expect(first.configurationVerdict == second.configurationVerdict)
    #expect(first.snapshotRevision == second.snapshotRevision)
    #expect(first.snapshotRevision?.isEmpty == false)
  }

  // @use-case:end backends.capabilities.a-probe-never-re-decides-admission#unit-tests.admission-and-snapshot-identity-do-not-move-with-it

  // @use-case:backends.capabilities.a-probe-never-re-decides-admission#unit-tests.every-configuration-fact-is-byte-identical-across-the-two-observations
  @Test func `every configuration fact is byte-identical across the two observations`()
    async throws
  {
    let seen = try await twoObservations()
    let (first, second) = (seen.first, seen.second)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    #expect(try encoder.encode(Facts(first)) == encoder.encode(Facts(second)))
  }

  // @use-case:end backends.capabilities.a-probe-never-re-decides-admission#unit-tests.every-configuration-fact-is-byte-identical-across-the-two-observations

  // @use-case:backends.capabilities.a-probe-never-re-decides-admission#unit-tests.the-second-call-probed-rather-than-serving-the-first-call-s-answer
  @Test func `the second call probed rather than serving the first call's answer`() async throws {
    let probe = try await twoObservations().probe
    #expect(await probe.requests.count == 2)
  }
  // @use-case:end backends.capabilities.a-probe-never-re-decides-admission#unit-tests.the-second-call-probed-rather-than-serving-the-first-call-s-answer
}

private extension AProbeNeverReDecidesAdmissionTests {
  /// The configuration half of a row: everything a probe is not allowed to move.
  struct Facts: Encodable {
    let id: String
    let kind: String
    let configuration: String
    let revision: String?
    let launchPreflight: String
    let modelListing: Bool
    init(_ row: BackendDescription) {
      id = row.id
      kind = row.kind
      configuration = row.configurationVerdict
      revision = row.snapshotRevision
      launchPreflight = row.launchPreflight
      modelListing = row.modelListing
    }
  }

  /// The same row seen twice, and the probe that was asked both times.
  struct Twice {
    let first: BackendDescription
    let second: BackendDescription
    let probe: MockEndpointProbe
  }

  func twoObservations() async throws -> Twice {
    let probe = MockEndpointProbe(answers: ["one.invalid": .answered(status: 200)])
    let rig = try await BackendListingRig.open(
      configuration: BackendFixtures
        .endpoints(["p": BackendFixtures.endpoint(host: "one.invalid")]),
      probe: probe,
    )
    let first = try await rig.list().rows
    // The endpoint goes away between the two calls, which is the only thing that
    // changes.
    await probe.answer("one.invalid", with: .stopped(.connectionRefused))
    let second = try await rig.list().rows
    await rig.close()
    return try Twice(
      first: #require(first.first { $0.id == "p" }),
      second: #require(second.first { $0.id == "p" }),
      probe: probe,
    )
  }
}
