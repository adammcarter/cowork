//: @use-case:catalogue.a_listing_that_did_not_happen_says_which_stop_it_reached
import Foundation
import Testing

/// A listing that did not happen says why, in cowork's own closed vocabulary —
/// and the reason is a WORD a caller can branch on rather than something the
/// endpoint wrote.
///
/// ```
///   credential_missing      the reference names nothing         → and NO SOCKET
///   credential_unusable     a source cowork could not read         IS OPENED
///   no_models_path          this dialect has none                  for either
///   http_status             the number, and nothing else from the response
///   malformed_body          not a listing. the WHOLE backend fails
///   incomplete_listing      `has_more` — never a catalogue of the first page
/// ```
///
/// The two pairs that must not collapse are the whole point. `credential_missing`
/// and `credential_unusable` are two different fixes — "you never set this"
/// against "it is on the machine and cowork could not use it" — and ADR 032
/// clause 14 exists because cowork once reported the second as the first. And a
/// malformed member fails the backend rather than being dropped: a listing with
/// one member quietly removed is a caller dispatching against a catalogue that
/// says a model does not exist when the provider says it does.
@Suite
struct ACatalogueSaysWhyItCouldNotAnswerJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let ids = ["red/one", "red/two"]

    /// A station whose one endpoint answers a perfectly good listing — so every
    /// arm below fails for the reason it names rather than because nothing was
    /// ever going to answer.
    private func station(named name: String, serving response: String? = nil,
                         credential: String? = nil,
                         kind: String = "openai_compatible") throws
        -> (environment: [String: String], endpoint: StubEndpoint)
    {
        let endpoint = try StubEndpoint(
            stage, named: name,
            replying: response ?? modelsResponse(rawIDs: Self.ids))
        try endpoint.start()
        let environment = try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port,
                              credential: credential, kind: kind))
        return (environment, endpoint)
    }

    // MARK: The two credential words, kept apart

    @Test func `refuses a credential that resolves to nothing before opening a socket`() throws {
        // BOTH halves in one test on purpose. The word alone is satisfied by a
        // build that asks the endpoint first and reports the credential
        // afterwards; the silent listener alone is satisfied by a build that
        // refuses every endpoint for any reason at all.
        #expect(canaryIsAbsent)
        let station = try station(named: "unreached",
                                  credential: "env:\(catalogueCredentialName)")
        defer { station.endpoint.stop() }
        #expect(station.endpoint.isUp, """
        the stub never bound its port, so an empty request log would prove only that nothing \
        could have arrived anyway: \(station.endpoint.trouble)
        """)

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", "\(row.raw)")
        #expect(row.faultValue == "env:\(catalogueCredentialName)", """
        a caller told a credential is unset and not WHICH one cannot fix it: \(row.raw)
        """)
        #expect(row.fault == CatalogueFault.credentialMissing, """
        the reference names nothing, and the row says `\(row.fault ?? "nothing")`. Absence has \
        its own word so a caller knows which of the two fixes to apply: \(row.raw)
        """)
        #expect(station.endpoint.received.isEmpty, """
        a request was sent to an endpoint whose credential could not be resolved. The gate is \
        before any network task can carry it: \(station.endpoint.received.prefix(400))
        """)
        #expect(station.endpoint.isUp, """
        the stub's one connection was consumed, so something reached it and then said nothing. \
        A connection opened is a disclosure the refusal was supposed to come before.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `keeps a credential source it could not read apart from one that is unset`() throws {
        // The `.env` is planted AFTER cowork is serving, and that is not a
        // trick: a file that is untrusted at start-up is a file start-up
        // preflight refuses to serve on, so resolution's own answer is only
        // observable this way (ADR 032 clause 12).
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "unreadable-source",
                                        replying: modelsResponse(rawIDs: Self.ids))
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port,
                              credential: "env:\(CredentialPayload.reference)"))

        var planting: Error?
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                // Mode 0644: one read bit for the rest of the world, and
                // otherwise a perfectly valid file that is right there.
                do { try self.stage.plantCredential(mode: 0o644) } catch { planting = error }
                return .call(id: 2, "backend_models", [:])
            },
        ], environment: environment)
        #expect(planting == nil, "the fixture could not be staged: \(String(describing: planting))")
        let answer = CatalogueAnswer(replies[2] ?? [:])

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.fault == CatalogueFault.credentialUnusable, """
        a source cowork could not read came back as `\(row.fault ?? "nothing")`. A key that is \
        present on disk and merely unreachable reported as missing is the exact false statement \
        ADR 032 was written to stop: \(row.raw)
        """)
        #expect(row.fault != CatalogueFault.credentialMissing, "\(row.raw)")
        #expect(endpoint.received.isEmpty, """
        the endpoint was contacted anyway: \(endpoint.received.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: A dialect with nowhere to ask

    @Test func `says a dialect has no models path rather than inventing one`() throws {
        #expect(canaryIsAbsent)
        let station = try station(named: "pathless", kind: "anthropic")
        defer { station.endpoint.stop() }
        #expect(station.endpoint.isUp, "\(station.endpoint.trouble)")

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", "\(row.raw)")
        #expect(row.fault == CatalogueFault.noModelsPath, """
        a dialect whose shape declares no models path came back as `\(row.fault ?? "nothing")`. \
        Giving it one from another dialect would address the wrong resource on a host the \
        configuration never described that way: \(row.raw)
        """)
        #expect(station.endpoint.received.isEmpty, """
        cowork asked a host it had no path to ask: \(station.endpoint.received.prefix(400))
        """)
        #expect(station.endpoint.isUp, "a connection was opened for a request with no path")
        #expect(canaryIsAbsent)
    }

    // MARK: What the response came to

    @Test func `reports a status number and nothing else the response carried`() throws {
        #expect(canaryIsAbsent)
        // Everything the endpoint controls is planted and conspicuous: the
        // reason phrase, a header, and the error body. A fault carrying any of
        // them is a fault carrying whatever a hostile endpoint chose to write.
        let refusal = httpResponse(
            503, "CATALOGUE-REASON-PHRASE",
            body: #"{"error":{"message":"CATALOGUE-BODY-MARKER"}}"#,
            headers: ["X-Trouble: CATALOGUE-HEADER-MARKER"])
        let station = try station(named: "refusing", serving: refusal)
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", "\(row.raw)")
        #expect(row.fault?.contains(CatalogueFault.httpStatus) == true, """
        a non-200 came back as `\(row.fault ?? "nothing")`: \(row.raw)
        """)
        // Beside the word rather than inside it: the fault stays one term a
        // caller can compare against a closed vocabulary, and what it is ABOUT
        // travels on its own line. A fault that sometimes carried a number and
        // sometimes did not could not be matched on at all.
        #expect(row.faultValue == "503", """
        the status NUMBER is what tells a quota from a bad path from a dead host, and the row \
        does not carry it: \(row.raw)
        """)
        for planted in ["CATALOGUE-REASON-PHRASE", "CATALOGUE-BODY-MARKER",
                        "CATALOGUE-HEADER-MARKER"] {
            #expect(!answer.raw.contains(planted), """
            `\(planted)` came from the endpoint and reached the caller. The reason is cowork's \
            own vocabulary, because a hostile endpoint writes its body: \(answer.raw.prefix(600))
            """)
        }
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [
        ("not JSON at all", "CATALOGUE-NOT-JSON-AT-ALL"),
        ("no data member", #"{"object":"list"}"#),
        ("data is not a list", #"{"data":"CATALOGUE-DATA-NOT-A-LIST"}"#),
        ("a member with no id", #"{"data":[{"object":"model"}]}"#),
        ("an id that is not a string", #"{"data":[{"id":42}]}"#),
        ("an id that is empty", #"{"data":[{"id":""}]}"#),
    ])
    func `refuses a body that is not a listing`(shape: String, body: String) throws {
        #expect(canaryIsAbsent)
        // One stage per test case — Swift Testing builds the suite afresh for
        // every argument — so one name is enough and cannot collide.
        let station = try station(named: "malformed", serving: httpResponse(200, "OK", body: body))
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"),
                               "\(shape): \(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", "\(shape): \(row.raw)")
        #expect(row.fault == CatalogueFault.malformedBody, """
        \(shape) came back as `\(row.fault ?? "nothing")`. A 200 decides nothing about whether \
        the body is a listing: \(row.raw)
        """)
        #expect(row.modelIDs.isEmpty, """
        \(shape) still produced model ids, so something was read out of a body cowork refused: \
        \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `fails the whole backend rather than dropping the member it could not read`()
        throws
    {
        // Dropping it is the helpful thing and the wrong one: the caller is
        // handed a catalogue that says a model does not exist while the provider
        // says it does, and nothing anywhere records that a member was removed.
        #expect(canaryIsAbsent)
        let station = try station(
            named: "one-bad-member",
            serving: httpResponse(
                200, "OK",
                body: #"{"data":[{"id":"CATALOGUE-GOOD-MEMBER"},{"object":"model"}]}"#))
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.fault == CatalogueFault.malformedBody, """
        one unreadable member left the row reporting `\(row.listing ?? "nothing")` / \
        `\(row.fault ?? "nothing")`: \(row.raw)
        """)
        #expect(!answer.raw.contains("CATALOGUE-GOOD-MEMBER"), """
        the readable member was rendered and the unreadable one was silently dropped. A partial \
        listing presented as a listing is a caller told a model does not exist: \
        \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `refuses a first page rather than calling it a catalogue`() throws {
        #expect(canaryIsAbsent)
        let station = try station(
            named: "more-to-come",
            serving: httpResponse(
                200, "OK",
                body: #"{"object":"list","has_more":true,"data":[{"id":"CATALOGUE-PAGE-ONE"}]}"#))
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", """
        a body saying there is more came back as a complete catalogue: \(row.raw)
        """)
        #expect(row.fault == CatalogueFault.incompleteListing, """
        `has_more` came back as `\(row.fault ?? "nothing")`. A first page presented as the \
        catalogue is a caller told the provider offers one model: \(row.raw)
        """)
        #expect(!answer.raw.contains("CATALOGUE-PAGE-ONE"), """
        the first page was rendered anyway: \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: Which stop it reached, when it never reached the endpoint at all

    @Test func `a refused connection and an unresolvable host are two different words`() throws {
        // The row's promise is that the fault is a word a caller can BRANCH on,
        // and the transport arm is where that is easiest to lose: all of these
        // end with no response, so collapsing them into `transport_fault` costs
        // nothing a test looking only for "it failed" would notice. They are
        // different fixes — check the port, check the name — and a caller told
        // `transport_fault` has to try all of them.
        //
        // Asserted as a PAIR as well as individually, so a build that renamed
        // the vocabulary consistently still has to keep the two distinct.
        #expect(canaryIsAbsent)
        // A port reserved and never listened on: the kernel refuses rather than
        // dropping, which is the arm `connection_refused` is the word for.
        let closed = try StubEndpoint(stage, named: "closed-port",
                                      replying: modelsResponse(rawIDs: Self.ids))
        let refusedPort = closed.port

        let refused = try catalogueAnswer(from: try stage.catalogueConfigured(
            stage.providerRow("served", port: refusedPort)))
        let unresolvable = try catalogueAnswer(from: try stage.catalogueConfigured(
            // `.invalid` is reserved by RFC 2606 and resolves nowhere, on any
            // network this suite could run on.
            stage.providerRow("served", baseURL: "http://cowork-no-such-host.invalid")))

        let refusedRow = try #require(refused.row("served"), "\(refused.raw.prefix(600))")
        let unresolvedRow = try #require(unresolvable.row("served"),
                                         "\(unresolvable.raw.prefix(600))")
        #expect(refusedRow.listing == "unavailable", "\(refusedRow.raw)")
        #expect(unresolvedRow.listing == "unavailable", "\(unresolvedRow.raw)")

        #expect(refusedRow.fault == CatalogueFault.connectionRefused, """
        nothing was listening on \(refusedPort) and the row says \
        `\(refusedRow.fault ?? "nothing")`. A caller reading that cannot tell a server that is \
        down from a name that does not resolve: \(refusedRow.raw)
        """)
        #expect(unresolvedRow.fault == CatalogueFault.hostNotFound, """
        a host that resolves nowhere says `\(unresolvedRow.fault ?? "nothing")`: \
        \(unresolvedRow.raw)
        """)
        #expect(refusedRow.fault != unresolvedRow.fault, """
        two transport stops needing two different fixes came back as the same word \
        `\(refusedRow.fault ?? "nothing")`, which is the collapse this vocabulary exists to prevent
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `crossing cowork's own ingress bound is reported as cowork's limit`() throws {
        // The ORDER is the rule, and the source comment records that this once
        // had it backwards. Cowork cancels its own receive at the ingress bound,
        // and that cancellation arrives looking exactly like a transport fault.
        // Read the fault first and cowork reports its own limit as something the
        // provider did — sending whoever is on call to a healthy endpoint.
        //
        // The observable difference is one word, and it decides who is at fault.
        #expect(canaryIsAbsent)
        // A body that would be a perfectly good listing if it were not far past
        // the 8 MiB bound, so this arm proves the BOUND was reached rather than
        // that a malformed body was refused for some other reason.
        let endpoint = try StubEndpoint(stage, named: "flooding", producing: """
        {
          printf 'HTTP/1.1 200 OK\\r\\nContent-Type: application/json\\r\\n\\r\\n'
          printf '{"object":"list","data":['
          awk 'BEGIN{for(i=0;i<400000;i++) printf "%s{\\"id\\":\\"vendor/model-number-%d\\"}", (i?",":""), i}'
          printf ']}'
        }
        """)
        try endpoint.start()
        defer { endpoint.stop() }

        let answer = try catalogueAnswer(from: try stage.catalogueConfigured(
            stage.providerRow("served", port: endpoint.port)))

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", "\(row.raw.prefix(400))")
        #expect(row.fault == CatalogueFault.responseTooLarge, """
        a response past cowork's own ingress bound is reported as \
        `\(row.fault ?? "nothing")`. That is cowork's limit described as the provider's fault, \
        and it sends somebody to debug an endpoint that did nothing wrong: \(row.raw.prefix(400))
        """)
        #expect(row.modelIDs.isEmpty, """
        models were rendered from a response cowork stopped reading part-way through: \
        \(row.modelIDs.count) line(s)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end catalogue.a_listing_that_did_not_happen_says_which_stop_it_reached
