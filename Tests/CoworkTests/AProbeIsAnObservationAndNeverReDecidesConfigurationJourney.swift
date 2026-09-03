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
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in
                endpoint.stop()
                // Across a WALL-CLOCK SECOND, deliberately. The revision has to
                // be a fact about the snapshot, so anything read per call and
                // folded into it is the defect this row is named for — but a
                // clock at one-second resolution reads the same in two calls
                // that land in the same second, and the equality below then
                // holds for a reason that has nothing to do with the rule.
                // Waiting for the second to turn makes the two derivations
                // differ whenever the digest is reading a clock at all, rather
                // than whenever the machine happened to be slow.
                waitForTheWallClockSecondToTurn()
                return .call(id: 3, "backend_list", [:])
            },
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
        #expect(first.snapshotRevision == second.snapshotRevision, """
        one resident server holding one configuration answered two revisions, \
        `\(first.snapshotRevision ?? "nothing")` then `\(second.snapshotRevision ?? "nothing")`. \
        Nothing about the snapshot changed between the calls — only the probe's result did — so \
        a caller comparing revisions is told the configuration was reloaded when it was not.
        """)
        #expect(canaryIsAbsent)
    }
}

/// Block until the system clock's second counter advances.
///
/// For assertions about a value that must NOT vary per call: two reads inside
/// one second cannot tell a constant from a clock, and a test that happens to
/// make both reads quickly proves nothing while passing.
private func waitForTheWallClockSecondToTurn() {
    let second = Int(Date().timeIntervalSince1970)
    while Int(Date().timeIntervalSince1970) == second {
        Thread.sleep(forTimeInterval: 0.02)
    }
}
//: @use-case:end capabilities.a_probe_is_an_observation_and_never_re_decides_configuration
