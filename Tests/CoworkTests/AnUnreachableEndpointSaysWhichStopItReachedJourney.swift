//: @use-case:capabilities.an_unreachable_endpoint_says_which_stop_it_reached
import Foundation
import Testing

/// Real loopback failures, through the real binary. The mixed arm is the only
/// journey that pays the probe bound: one live endpoint, one refused port and
/// two hanging accepts must settle in about one bound rather than two in series.
@Suite
struct AnUnreachableEndpointSaysWhichStopItReachedJourney {
    private let stage: JourneyStage

    init() throws { stage = try JourneyStage() }

    @Test func `names a refused connection as the stop it reached`() throws {
        #expect(canaryIsAbsent)
        let port = try vacatedPort()
        let started = Date()

        let answer = try capabilityAnswer(
            from: try stage.catalogueConfigured(stage.providerRow("refused", port: port)))
        let elapsed = Date().timeIntervalSince(started)
        let row = try #require(answer.row("refused"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "unreachable", "\(row.fields)")
        #expect(row["reachability-fault"] == "connection_refused")
        #expect(row["reachability-basis"] == "live_probe")
        #expect(isUTCReachabilityInstant(row["reachability-observed-at"]))
        #expect(elapsed < 2, "a local refusal took \(elapsed) seconds")
        #expect(canaryIsAbsent)
    }

    @Test func `settles live refused and hanging rows concurrently`() throws {
        #expect(canaryIsAbsent)
        let live = try StubEndpoint(
            stage, named: "mixed-live",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try live.start()
        defer { live.stop() }
        let hanging = try StubEndpoint(stage, named: "mixed-hanging", hangingForSeconds: 3)
        try hanging.start()
        defer { hanging.stop() }
        let otherHanging = try StubEndpoint(
            stage, named: "mixed-hanging-two", hangingForSeconds: 3)
        try otherHanging.start()
        defer { otherHanging.stop() }
        let refused = try vacatedPort()
        let environment = try stage.catalogueConfigured(
            stage.providerRow("live", port: live.port)
                + stage.providerRow("refused", port: refused)
                + stage.providerRow("hanging", port: hanging.port)
                + stage.providerRow("hanging-two", port: otherHanging.port))

        let started = Date()
        let answer = try capabilityAnswer(from: environment)
        let elapsed = Date().timeIntervalSince(started)
        let liveRow = try #require(answer.row("live"), "\(answer.raw.prefix(600))")

        try #require(liveRow["reachability"] == "reachable", "\(liveRow.fields)")
        #expect(liveRow["reachability-http"] == "200")
        #expect(answer.row("refused")?["reachability"] == "unreachable")
        #expect(answer.row("refused")?["reachability-fault"] == "connection_refused")
        #expect(answer.row("hanging")?["reachability"] == "unreachable")
        #expect(answer.row("hanging")?["reachability-fault"] == "timeout")
        #expect(answer.row("hanging-two")?["reachability"] == "unreachable")
        #expect(answer.row("hanging-two")?["reachability-fault"] == "timeout")
        #expect(elapsed >= 2.5, "the hanging accept did not pay the three-second probe bound")
        #expect(elapsed < 5.5,
                "two three-second hangs cost \(elapsed) seconds, so they ran in series")
        #expect(live.request.count == 1, "\(live.request.summary)")
        #expect(hanging.request.count == 1, "\(hanging.request.summary)")
        #expect(otherHanging.request.count == 1, "\(otherHanging.request.summary)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end capabilities.an_unreachable_endpoint_says_which_stop_it_reached
