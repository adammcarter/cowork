//: @use-case:dispatch.redaction.an_endpoint_credential_the_provider_echoed_is_redacted
//: @use-case:dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.an_endpoint_credential_the_provider_echoed_is_redacted`.
///
/// The endpoint path resolves its credential somewhere else entirely
/// (`Dispatcher.swift:1572`, through `Provider.resolvedCredential`) and freezes
/// its rings somewhere else again (`EndpointRelay.swift:685`, from a body that
/// arrived over a socket rather than off a pipe). The CLI rows say nothing about
/// it, and the spike that measured the exposure did not exercise it — so it gets
/// its own row and its own measurement.
///
/// Measured here, on 2026-08-12, against the real binary: a provider whose
/// response body contains the value cowork sent it puts that value into
/// `status`, into `output`, into `record.json` and into the sealed generation.
///
/// **A provider echoing the key back is the ordinary case, not an exotic one.**
/// An authentication failure body that quotes the presented token, a gateway
/// that reflects its headers in a debug field, a model asked to repeat its
/// instructions — every one of them lands the resolved value in a body cowork
/// retains verbatim, and `EndpointRelay.refused` deliberately keeps a refused
/// body whole because it is the only thing that tells a quota from a bad
/// request.
///
/// **There is no live mirror on this path**, which is why this row asserts four
/// boundaries and not five: `LiveMirror` is constructed only in `Guardian`
/// (`Guardian.swift:598`), and an endpoint dispatch has no `live/` directory at
/// all. The journey asserts that too, so a future build that grows one does not
/// silently acquire an unasserted boundary.
@Suite
struct AnEndpointCredentialTheProviderEchoedIsRedactedJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(
            stage, named: "echoing",
            replying: completionResponse(
                saying: RedactedCredential.surrounded(RedactedCredential.endpoint)))
        try endpoint.start()
    }

    @Test func `a provider that says the key back does not put it in the record`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, """
        the stub never bound its port, so nothing could have been relayed and every \
        assertion below is about a dispatch that never happened: \(endpoint.trouble)
        """)
        let secret = RedactedCredential.endpoint
        var environment = try stage.endpointConfigured(
            port: endpoint.port, credential: "env:\(RedactedCredential.reference)")
        environment[RedactedCredential.reference] = secret

        let evidence = try redactionEvidence(
            backend: "omlx/qwen", task: "REDACTION-006: answer, and say nothing else",
            in: environment)

        // ANTI-VACUITY. Two halves, and both are needed: that cowork actually
        // RESOLVED this value on this dispatch, and that the body it came back
        // with was actually retained.
        #expect(endpoint.request["Authorization"] == "Bearer \(secret)", """
        cowork did not present this value to the provider, so it never resolved it and \
        clause 7 has nothing to say about the bytes below. It presented \
        `\(endpoint.request["Authorization"] ?? "no Authorization header at all")`.
        """)
        #expect(spokenOnStdout(evidence.waited).contains(RedactedCredential.head), """
        the provider's body was not retained at all, so its not carrying the credential \
        proves nothing: \(evidence.waited.suffix(500))
        """)
        #expect(evidence.sealed != nil, "an endpoint dispatch sealed no generation")
        #expect(!evidence.liveDirectoryRemains, """
        an endpoint dispatch left a `live/` directory behind. There is no `LiveMirror` on \
        this path today, and one that appeared without a row is an output boundary nothing \
        asserts.
        """)

        for (what, text) in evidence.everyRendering {
            let run = longestRun(of: secret, in: text)
            #expect(run == nil, """
            \(what) carries \(run?.count ?? 0) bytes of the credential cowork resolved for \
            this endpoint dispatch. The value was resolved at `Dispatcher.swift:1572` and \
            the body was frozen at `EndpointRelay.swift:685` — a fix that only covers the \
            process path leaves this open: \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.an_endpoint_credential_the_provider_echoed_is_redacted
//: @use-case:end dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown
