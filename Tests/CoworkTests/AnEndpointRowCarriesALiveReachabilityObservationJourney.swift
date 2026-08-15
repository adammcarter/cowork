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

    @Test func `keeps a status that arrived even when the connection died after it`() throws {
        // The PRECEDENCE, and the only shape that can see it. Both arms above
        // deliver a status with nothing following it, so a build that let any
        // later fault veto the status satisfies them exactly.
        //
        // Here the endpoint answers 200 with a Content-Length it never
        // delivers, then closes — so the receive carries a status AND a
        // transport fault. Something answered, and the row's whole job is to
        // say so. Ranking the fault first reports a live endpoint as
        // unreachable because its body was cut, which is an observation about
        // the body and not about whether anyone was home.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "cut-after-status", producing: """
        {
          printf 'HTTP/1.1 200 OK\\r\\nContent-Type: application/json\\r\\nContent-Length: 100000\\r\\n\\r\\n'
          printf '{"data":['
        }
        """)
        try endpoint.start()
        defer { endpoint.stop() }

        // ASSERT THE STUB IS LISTENING BEFORE ASKING ANYTHING ABOUT IT.
        //
        // `start()` returns once the server shell is launched; the socket is
        // bound a moment later. A probe that arrives first gets
        // `connection_refused` — which is a true observation about a port that
        // was not open, and says NOTHING about the precedence rule under test.
        // This test failed exactly that way under full-suite load on
        // 2026-08-15 while passing in isolation.
        //
        // A red that means EITHER "the rule broke" OR "the machine was busy"
        // is worse than no test: it teaches its own failures to be explained
        // away. The precondition is asserted rather than assumed, and it fails
        // in its own words when the stub is what went wrong.
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")

        let answer = try capabilityAnswer(from: try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port)))
        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")

        #expect(row["reachability"] == "reachable", """
        an endpoint that answered 200 and then dropped the connection is reported as \
        `\(row["reachability"] ?? "nothing")`. A status is proof something answered, and a fault \
        that arrived after it cannot un-answer it: \(row.fields)
        """)
        #expect(row["reachability-http"] == "200", """
        the status that arrived is not carried: \(row.fields)
        """)
        #expect(row["reachability-fault"] == nil, """
        a reachable row carries a fault as well as a status, so a caller cannot tell which of \
        the two it is being told: \(row.fields)
        """)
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
