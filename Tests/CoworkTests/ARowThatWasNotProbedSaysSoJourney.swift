//: @use-case:capabilities.a_row_that_was_not_probed_says_so
import Foundation
import Testing

/// Two reachable listeners behind gates that stop before transport: one row's
/// credential resolves to nothing and the other dialect declares no models
/// path. A second pathless row carries hostile URL components. Every row must
/// name why no request was made without disclosing those components, and both
/// listeners must remain untouched.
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
                + stage.providerRow("pathless", port: pathless.port, kind: "anthropic")
                + stage.providerRow(
                    "redacted-pathless",
                    baseURL: "http://user:secret-USERINFO-77@127.0.0.1/path#frag",
                    kind: "anthropic"))

        let answer = try capabilityAnswer(from: environment)
        let row = try #require(answer.row("missing"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "not_probed", "\(row.fields)")
        #expect(row["reachability-fault"] == "credential_missing")
        #expect(row["reachability-fault-value"] == "env:CAPABILITY_MISSING_JOURNEY_KEY")
        #expect(row["reachability-http"] == nil)
        #expect(row["reachability-basis"] == nil)
        #expect(row["reachability-observed-at"] == nil)
        #expect(answer.row("pathless")?["reachability"] == "not_probed")
        #expect(answer.row("pathless")?["reachability-fault"] == "no_models_path")
        #expect(answer.row("pathless")?["reachability-basis"] == nil)
        #expect(answer.row("redacted-pathless")?["reachability"] == "not_probed")
        #expect(answer.row("redacted-pathless")?["reachability-fault"] == "no_models_path")
        #expect(answer.row("redacted-pathless")?["reachability-basis"] == nil)
        #expect(answer.row("redacted-pathless")?.display("endpoint") == "http://127.0.0.1")
        for planted in ["user", "secret-USERINFO-77", "frag"] {
            #expect(!answer.raw.contains(planted),
                    "`\(planted)` escaped the endpoint display boundary: \(answer.raw)")
        }
        #expect(missing.request.count == 0, "\(missing.request.summary)")
        #expect(pathless.request.count == 0, "\(pathless.request.summary)")
        #expect(missing.isUp && pathless.isUp, "a not-probed row consumed a listener")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end capabilities.a_row_that_was_not_probed_says_so
