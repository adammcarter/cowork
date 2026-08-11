//: @use-case:capabilities.an_endpoint_row_carries_a_live_reachability_observation
import Foundation
import Testing

/// One live `capabilities` call, through the real binary and onto a listener the
/// journey owns. An HTTP answer is proof that something answered and never more:
/// both 200 and 401 are reachable, with the status carried verbatim.
@Suite
struct AnEndpointRowCarriesALiveReachabilityObservationJourney {
    private let stage: JourneyStage

    init() throws { stage = try JourneyStage() }

    private func station(status: Int, reason: String, named name: String) throws
        -> (environment: [String: String], endpoint: StubEndpoint)
    {
        let endpoint = try StubEndpoint(
            stage, named: name,
            replying: httpResponse(status, reason, body: #"{"ignored":"body"}"#))
        try endpoint.start()
        return (try stage.catalogueConfigured(stage.providerRow("served", port: endpoint.port)),
                endpoint)
    }

    @Test func `reports a live HTTP answer with its observation provenance`() throws {
        #expect(canaryIsAbsent)
        let station = try station(status: 200, reason: "OK", named: "reachable-200")
        defer { station.endpoint.stop() }

        let answer = try capabilityAnswer(from: station.environment)
        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "reachable", "\(row.fields)")
        #expect(row["reachability-http"] == "200")
        #expect(row["reachability-basis"] == "live_probe")
        #expect(isUTCReachabilityInstant(row["reachability-observed-at"]))
        #expect(station.endpoint.request.count == 1, "\(station.endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `reports an authentication stop as reachable rather than judging it`() throws {
        #expect(canaryIsAbsent)
        let station = try station(status: 401, reason: "Unauthorized", named: "reachable-401")
        defer { station.endpoint.stop() }

        let answer = try capabilityAnswer(from: station.environment)
        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "reachable", "\(row.fields)")
        #expect(row["reachability-http"] == "401")
        #expect(station.endpoint.request.count == 1, "\(station.endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `gets the models path and authenticates only the declared row`() throws {
        let requestStage = try JourneyStage()
        let guarded = try StubEndpoint(
            requestStage, named: "probe-guarded",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try guarded.start()
        defer { guarded.stop() }
        let open = try StubEndpoint(
            requestStage, named: "probe-open",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try open.start()
        defer { open.stop() }
        var environment = try requestStage.catalogueConfigured(
            requestStage.providerRow("guarded", port: guarded.port,
                                     credential: "env:CAPABILITY_REQUEST_KEY")
                + requestStage.providerRow("open", port: open.port))
        environment["CAPABILITY_REQUEST_KEY"] = "CAPABILITY-REQUEST-SECRET-92af"

        let answer = try capabilityAnswer(from: environment)
        let guardedRow = try #require(answer.row("guarded"), "\(answer.raw.prefix(600))")

        try #require(guardedRow["reachability"] == "reachable", "\(guardedRow.fields)")
        for endpoint in [guarded, open] {
            #expect(endpoint.request.count == 1, "\(endpoint.request.summary)")
            #expect(endpoint.request.requestLine == "GET /v1/models HTTP/1.1",
                    "\(endpoint.request.summary)")
            #expect(endpoint.request.body.isEmpty, "\(endpoint.request.summary)")
            #expect(endpoint.request["Content-Type"] == nil, "\(endpoint.request.summary)")
        }
        #expect(guarded.request["Authorization"]
            == "Bearer CAPABILITY-REQUEST-SECRET-92af", "\(guarded.request.summary)")
        #expect(open.request["Authorization"] == nil, "\(open.request.summary)")
        #expect(!open.request.raw.contains("CAPABILITY-REQUEST-SECRET-92af"),
                "\(open.request.summary)")
    }
}
//: @use-case:end capabilities.an_endpoint_row_carries_a_live_reachability_observation
