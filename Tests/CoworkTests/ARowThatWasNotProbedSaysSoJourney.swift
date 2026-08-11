//: @use-case:capabilities.a_row_that_was_not_probed_says_so
import Foundation
import Testing

/// Two reachable listeners behind gates that stop before transport: one row's
/// credential resolves to nothing and the other dialect declares no models
/// path. Both rows must name why no request was made, and both listeners must
/// remain untouched.
@Suite
struct ARowThatWasNotProbedSaysSoJourney {
    private let stage: JourneyStage

    init() throws { stage = try JourneyStage() }

    @Test func `names why each row was not probed and opens no socket`() throws {
        #expect(canaryIsAbsent)
        let missing = try StubEndpoint(
            stage, named: "not-probed-missing",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try missing.start()
        defer { missing.stop() }
        let pathless = try StubEndpoint(
            stage, named: "not-probed-pathless",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try pathless.start()
        defer { pathless.stop() }
        let environment = try stage.catalogueConfigured(
            stage.providerRow("missing", port: missing.port,
                              credential: "env:CAPABILITY_MISSING_JOURNEY_KEY")
                + stage.providerRow("pathless", port: pathless.port, kind: "anthropic"))

        let answer = try capabilityAnswer(from: environment)
        let row = try #require(answer.row("missing"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "not_probed", "\(row.fields)")
        #expect(row["reachability-fault"] == "credential_missing")
        #expect(row["reachability-fault-value"] == "env:CAPABILITY_MISSING_JOURNEY_KEY")
        #expect(row["reachability-http"] == nil)
        #expect(row["reachability-observed-at"] == nil)
        #expect(answer.row("pathless")?["reachability"] == "not_probed")
        #expect(answer.row("pathless")?["reachability-fault"] == "no_models_path")
        #expect(missing.request.count == 0, "\(missing.request.summary)")
        #expect(pathless.request.count == 0, "\(pathless.request.summary)")
        #expect(missing.isUp && pathless.isUp, "a not-probed row consumed a listener")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end capabilities.a_row_that_was_not_probed_says_so
