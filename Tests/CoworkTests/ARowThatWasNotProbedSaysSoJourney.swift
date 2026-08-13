//: @use-case:capabilities.a_row_that_was_not_probed_says_so
import Foundation
import Testing

/// Two reachable listeners behind gates that stop before transport: one row's
/// credential resolves to nothing and the other dialect declares no models
/// path. A second pathless row carries hostile URL components. Every row must
/// name why no request was made without disclosing those components, and both
/// listeners must remain untouched.
///
/// The hostile components are a path, a query and a fragment, and no longer a
/// userinfo: `user:secret@host` does not load at all now, so a row carrying one
/// is not a state a probe can be handed. `ABrokenFileIsRefusedJourney` holds
/// that gate. The query NAME is `probe-77` rather than `key`, for the same
/// reason and with the same effect — a credential-shaped name is refused where
/// the file is read, while a secret-shaped VALUE under a plain name still
/// arrives here and must still stop at the display boundary.
@Suite
struct ARowThatWasNotProbedSaysSoJourney {
    private let stage: JourneyStage

    /// A value on the machine that the redacted row's credential reference
    /// names. Never a real key, and nothing here exports it but this journey.
    ///
    /// **It is set and never read, so the arm below is a forward guard and not
    /// evidence.** `Capabilities.prepared` settles a row on `.noModelsPath`
    /// (`Capabilities.swift:310`) BEFORE it reaches `resolvedCredential`
    /// (`:316`), and `anthropic` is precisely the dialect with no models path —
    /// which is why this row reads `no_models_path` at all. Cowork therefore
    /// never looks this variable up, and its absence from the answer is not the
    /// display boundary redacting a resolved credential. Read as that, it is a
    /// claim the test does not support; the brief that asked for this row made
    /// exactly that mistake, which is why it is written down here.
    ///
    /// What the arm WOULD catch is a build that resolved credentials eagerly,
    /// ahead of the gate, and put the value on a row. Measured: under a mutation
    /// that removed the display boundary outright — `Capabilities.redacted`
    /// returning its argument unchanged — the four URL-component arms and the
    /// `display("endpoint")` equality all failed and this arm did not. That is
    /// the expected result rather than a defect in the test. Those five are this
    /// journey's load-bearing assertions; this one guards a different door, and
    /// keeping it costs nothing as long as nobody counts it twice.
    private let pathlessSecret = "CAPABILITY-PATHLESS-SECRET-77"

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
        var environment = try stage.catalogueConfigured(
            stage.providerRow("missing", port: missing.port,
                              credential: "env:CAPABILITY_MISSING_JOURNEY_KEY")
                + stage.providerRow("pathless", port: pathless.port, kind: "anthropic")
                + stage.providerRow(
                    "redacted-pathless",
                    baseURL: "http://127.0.0.1/path-SECRET-77?probe-77=query-SECRET-77"
                        + "#frag-SECRET-77",
                    credential: "env:CAPABILITY_PATHLESS_JOURNEY_KEY",
                    kind: "anthropic"))
        environment["CAPABILITY_PATHLESS_JOURNEY_KEY"] = pathlessSecret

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
        // The reference `env:CAPABILITY_PATHLESS_JOURNEY_KEY` is deliberately
        // NOT on this list: a reference is not a secret, and the `missing` row
        // above states its own reference as a fault value on purpose. What must
        // not appear is the VALUE the reference names.
        //
        // The four URL components are this journey's load-bearing arms.
        // `pathlessSecret` is NOT one of them, and its declaration says why:
        // cowork never reads that variable, because `no_models_path` settles
        // the row first. It is a forward guard against eager credential
        // resolution, not evidence that anything was redacted.
        for planted in ["path-SECRET-77", "probe-77", "query-SECRET-77",
                        "frag-SECRET-77", pathlessSecret] {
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
