//: @use-case:capabilities.an_endpoint_row_discloses_only_observed_facts
import Foundation
import Testing

/// A probe carries cowork's observation and none of the remote endpoint's
/// words. The source redirects to a second live listener and reflects its
/// bearer credential through every response surface; the target must stay
/// untouched and every planted value must stop at the boundary.
@Suite
struct AnEndpointRowDisclosesOnlyObservedFactsJourney {
    private let stage: JourneyStage
    private let secret = "CAPABILITY-REFLECTED-TOKEN-7d31"

    init() throws { stage = try JourneyStage() }

    @Test func `carries the status and nothing the endpoint wrote`() throws {
        #expect(canaryIsAbsent)
        let target = try StubEndpoint(
            stage, named: "redirect-target",
            replying: httpResponse(200, "OK", body: #"{"target":"contacted"}"#))
        try target.start()
        defer { target.stop() }

        let location = "http://127.0.0.1:\(target.port)/REMOTE-LOCATION-7d31"
        let source = try StubEndpoint(
            stage, named: "reflecting-redirect",
            replying: httpResponse(
                302, "REMOTE-REASON-7d31", body: secret,
                headers: ["Location: \(location)", "X-Reflected: \(secret)"]))
        try source.start()
        defer { source.stop() }

        var environment = try stage.catalogueConfigured(stage.providerRow(
            "served",
            // `?probe-7d31=` rather than `?key=`: a credential-shaped query
            // NAME is refused where the file is read now, so `?key=` is a state
            // no probe can be handed. The VALUE still arrives, under a name the
            // reader admits, which is exactly the case this boundary must hold.
            baseURL: "http://127.0.0.1:\(source.port)/CONFIG-PATH-7d31?probe-7d31=CONFIG-QUERY-7d31",
            credential: "env:CAPABILITY_REFLECTED_KEY"))
        environment["CAPABILITY_REFLECTED_KEY"] = secret

        let answer = try capabilityAnswer(from: environment)
        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "reachable", "\(row.fields)")
        #expect(row["reachability-http"] == "302")
        #expect(row.display("endpoint") == "http://127.0.0.1:\(source.port)")
        #expect(source.request["Authorization"] == "Bearer \(secret)",
                "\(source.request.summary)")
        #expect(source.request.body.isEmpty, "\(source.request.summary)")
        #expect(target.request.count == 0, "\(target.request.summary)")
        #expect(target.isUp, "a redirect consumed the target listener")

        for planted in [secret, "CAPABILITY_REFLECTED_KEY", "REMOTE-REASON-7d31",
                        "REMOTE-LOCATION-7d31", "CONFIG-PATH-7d31",
                        "probe-7d31", "CONFIG-QUERY-7d31"] {
            #expect(!answer.raw.contains(planted),
                    "`\(planted)` crossed the capability boundary: \(answer.raw.prefix(600))")
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end capabilities.an_endpoint_row_discloses_only_observed_facts
