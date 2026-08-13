import Foundation
import Testing

/// A configured endpoint is not an adversary, but it is not cowork either — and
/// it sees the credential cowork sent it. So nothing it wrote reaches the
/// caller, and nothing a `base_url` carries beyond scheme, host and port does
/// either.
///
/// ```
///   THE REFLECTION   the endpoint answers 401 with the bearer token it was
///                    given, in its error body. A build that quoted a response
///                    body into its fault hands the credential straight back to
///                    whoever asked for a catalogue.
///
///   THE URL          `http://host/v1/private?region=…#frag` is a legal
///                    `base_url`, and its path, its query and its fragment are
///                    all places an API key ends up. A row reports the three
///                    parts that identify the endpoint and not one part more.
/// ```
///
/// **Userinfo is no longer one of these arms, and that is a promotion rather
/// than a gap.** `user:token@host` and a credential-shaped query NAME like
/// `?key=` are both refused where the file is READ now, so neither is a state
/// this boundary can ever be handed — the load-time gate is the stronger place
/// to stop them, and `ABrokenFileIsRefusedJourney` holds it there ("a base_url
/// carrying the secret in its userinfo", "…in a query parameter"). What the
/// reader still admits, deliberately, is a secret-shaped VALUE under a benign
/// name: matching is on the query name, so `?region=t0ps3cret-catalogue` loads
/// cleanly. That is the seam this journey is now about, and the arm that used
/// to be `someone:` is the RESOLVED credential instead — the one secret that
/// unavoidably reaches this boundary, because cowork itself puts it there.
///
/// The reflection is STATIC rather than echoed back by the fixture, and
/// deliberately: the journey knows the token, so the stub can be told to write
/// it, and the arm that proves the endpoint really was given it is the
/// `Authorization` header on the recorded request. A shell fixture reading its
/// own request log back into its response would prove the same thing and could
/// fail for reasons about `nc`.
///
/// `urlSecret` is a file-level constant rather than a static member because
/// `@Test(arguments:)` cannot see `Self`: spelling the same secret twice, once
/// in the URL and once in the arm, is a mismatch nobody would notice — the arm
/// would search the answer for a string the fixture never planted and pass
/// forever.
private let urlSecret = "t0ps3cret-catalogue"

@Suite
struct NothingTheEndpointWroteComesBackOutJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `never quotes a response body, even when the body is the credential`() throws {
        #expect(canaryIsAbsent)
        let reflected = httpResponse(401, "Unauthorized", body: """
        {"error":{"message":"CATALOGUE-REFLECTED you sent Bearer \(catalogueSecret)",\
        "token":"\(catalogueSecret)"}}
        """)
        let endpoint = try StubEndpoint(stage, named: "reflecting", replying: reflected)
        try endpoint.start()
        defer { endpoint.stop() }
        var environment = try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port,
                              credential: "env:\(catalogueCredentialName)"))
        environment[catalogueCredentialName] = catalogueSecret

        let answer = try catalogueAnswer(from: environment)

        // The anti-vacuity half: the endpoint really was handed the secret, so
        // the absence below is cowork withholding it rather than the fixture
        // never having had it.
        #expect(endpoint.request["Authorization"] == "Bearer \(catalogueSecret)", """
        the credential never reached the endpoint, so nothing here is about a reflection: \
        \(endpoint.request.summary)
        """)
        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.fault?.contains(CatalogueFault.httpStatus) == true, """
        a 401 came back as `\(row.fault ?? "nothing")`: \(row.raw)
        """)
        #expect(!answer.raw.contains(catalogueSecret), """
        THE CREDENTIAL CAME BACK OUT. An endpoint wrote it into its error body and cowork \
        relayed the body: \(answer.raw.prefix(600))
        """)
        #expect(!answer.raw.contains("CATALOGUE-REFLECTED"), """
        the response body reached the caller. It is a sink a secret may re-enter through, which \
        is why the reason is cowork's own vocabulary and never the endpoint's words: \
        \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [catalogueSecret, urlSecret, "/v1/private", "region=", "frag"])
    func `never puts a path, a query or the credential in an answer`(fragment: String) throws {
        // A `base_url` is a free string somebody wrote in a file, and every one
        // of these fragments is a place an API key is routinely found. The row
        // loses a convenience by reporting three parts; echoing the rest could
        // lose a key.
        //
        // The credential is the fifth arm and the only one cowork puts on the
        // wire itself: it is resolved from the environment, sent as a bearer,
        // and must still not come back out in the answer.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "planted",
                                        replying: modelsResponse(rawIDs: ["red/one"]))
        try endpoint.start()
        defer { endpoint.stop() }
        let planted = "http://127.0.0.1:\(endpoint.port)"
            + "/v1/private?region=\(urlSecret)#frag"
        var environment = try stage.catalogueConfigured(
            stage.providerRow("served", baseURL: planted,
                              credential: "env:\(catalogueCredentialName)"))
        environment[catalogueCredentialName] = catalogueSecret

        let answer = try catalogueAnswer(from: environment)

        // The anti-vacuity half, as the sibling test above has it: the endpoint
        // really was handed the secret, so an absent `catalogueSecret` below is
        // cowork withholding it rather than the fixture never having had it.
        #expect(endpoint.request["Authorization"] == "Bearer \(catalogueSecret)", """
        the credential never reached the endpoint, so its absence from the answer proves \
        nothing: \(endpoint.request.summary)
        """)
        #expect(answer.rows.count == 2, """
        the station's two backends did not both produce a row, so an absent fragment proves \
        only that nothing came back: \(answer.raw.prefix(600))
        """)
        #expect(!answer.raw.contains(fragment), """
        `\(fragment)` reached the caller. An endpoint is reported as scheme, host and port — the \
        three parts that identify it, and not one part more: \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
