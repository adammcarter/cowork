//: @use-case:capabilities.a_probe_is_an_observation_and_never_re_decides_configuration
import Foundation
import Testing

/// Two calls in one resident server. The endpoint changes from answering to
/// refusing between them; reachability must change, while the configuration
/// admission and snapshot revision remain byte-identical.
@Suite
struct AProbeIsAnObservationAndNeverReDecidesConfigurationJourney {
    private let stage: JourneyStage

    init() throws { stage = try JourneyStage() }

    @Test func `probes every call without changing the configuration facts`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(
            stage, named: "one-observation",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "capabilities", [:]) },
            { _ in endpoint.stop(); return .call(id: 3, "capabilities", [:]) },
        ], environment: environment)
        let first = CapabilityAnswer(replies[2] ?? [:])
        let second = CapabilityAnswer(replies[3] ?? [:])
        let before = try #require(first.row("served"), "\(first.raw.prefix(600))")

        try #require(before["reachability"] == "reachable", "\(before.fields)")
        #expect(before["reachability-http"] == "200")
        #expect(second.row("served")?["reachability"] == "unreachable")
        #expect(second.row("served")?["reachability-fault"] == "connection_refused")
        #expect(before["configuration-admission"]
            == second.row("served")?["configuration-admission"])
        #expect(first.snapshotRevision == second.snapshotRevision)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end capabilities.a_probe_is_an_observation_and_never_re_decides_configuration
