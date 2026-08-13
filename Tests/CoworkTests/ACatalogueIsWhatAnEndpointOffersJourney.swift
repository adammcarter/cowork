import Foundation
import Testing

/// The eleventh tool answering the question it exists for: what does this
/// endpoint SAY it offers?
///
/// ```
///   backend-id: served
///   listing: catalogue          asked, and it answered
///   model-count: 3              the number of `model-id` lines BELOW it
///   model-id: 01-ai/yi-large
///   model-id: adept/fuyu-8b
///   model-id: meta/llama-3
/// ```
///
/// Three claims, and the third is the one a build gets wrong by being helpful.
/// `model-count` counts ENTRIES rendered, not distinct ids: a provider that
/// lists the same id twice has said something about itself, and a catalogue that
/// quietly deduplicated would be cowork editing the answer it was asked to
/// relay. `{"data":[]}` is the same rule facing the other way — an endpoint that
/// offers nothing has ANSWERED, and reporting that as `unavailable` would
/// collapse "it said none" into "it did not say", which is the whole reason the
/// design has three states rather than two.
@Suite
struct ACatalogueIsWhatAnEndpointOffersJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let ids = ["01-ai/yi-large", "adept/fuyu-8b", "meta/llama-3"]

    private func station(serving response: String, named name: String) throws
        -> (environment: [String: String], endpoint: StubEndpoint)
    {
        let endpoint = try StubEndpoint(stage, named: name, replying: response)
        try endpoint.start()
        return (try stage.catalogueConfigured(stage.providerRow("served", port: endpoint.port)),
                endpoint)
//: @use-case:catalogue.an_endpoints_own_listing_comes_back_whole
    }

    @Test func `renders every model the endpoint listed, and counts what it rendered`() throws {
        #expect(canaryIsAbsent)
        let station = try station(serving: modelsResponse(rawIDs: Self.ids), named: "offering")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), """
        no row for the one endpoint this station names, so nothing below is about a catalogue: \
        \(answer.raw.prefix(600))
        """)
        #expect(row.listing == "catalogue", """
        the endpoint answered and the row does not say so. `catalogue` is the word for asked \
        AND answered: \(row.raw)
        """)
        #expect(row.modelIDs == Self.ids, """
        the ids the endpoint listed are not the ids the row rendered, in that order: \
        \(row.modelIDs)
        """)
        #expect(row.modelCount == row.modelIDs.count, """
        `model-count` is \(row.modelCount.map(String.init) ?? "absent") beside \
        \(row.modelIDs.count) rendered `model-id` lines. A count that disagrees with the list \
        under it tells a caller a page is complete when it is not: \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `answers an empty listing rather than calling it unavailable`() throws {
        // `{"data":[]}` is an ANSWER. A build that reported it as `unavailable`
        // would send a caller looking for a credential or a network fault that
        // does not exist — and would make "it offers nothing" and "it did not
        // say" the same sentence, which is exactly what the three states exist
        // to keep apart.
        #expect(canaryIsAbsent)
        let station = try station(serving: httpResponse(200, "OK", body: #"{"data":[]}"#),
                                  named: "empty")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "catalogue", """
        an endpoint that answered with an empty list was reported as `\(row.listing ?? "nothing")`. \
        It was asked and it answered; the answer was none: \(row.raw)
        """)
        #expect(row.fault == nil, """
        an answer carries no fault. A reason beside a listing that succeeded is cowork stating \
        something that did not happen: \(row.raw)
        """)
        #expect(row.modelCount == 0, "\(row.raw)")
        #expect(row.modelIDs.isEmpty, "\(row.raw)")
        #expect(canaryIsAbsent)
    }

    @Test func `renders a repeated id twice rather than filtering the answer`() throws {
        // Filtering would be cowork editing what the provider said. The count
        // follows the same rule: it counts entries, and a build that counted
        // distinct ids would report 2 above a list of 3.
        #expect(canaryIsAbsent)
        let repeated = ["adept/fuyu-8b", "01-ai/yi-large", "adept/fuyu-8b"]
        let station = try station(serving: modelsResponse(rawIDs: repeated), named: "repeating")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.modelIDs == repeated, """
        the duplicate was dropped or reordered. What the provider listed is what the row \
        renders: \(row.modelIDs)
        """)
        #expect(row.modelCount == 3, """
        `model-count` is \(row.modelCount.map(String.init) ?? "absent"). It counts ENTRIES, and \
        counting distinct ids would put a number above the list that disagrees with it: \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `asks the models path the row declared rather than the dialect's own`() throws {
        // A DECLARED PATH WINS, and the WIRE is the only place that is
        // observable from here. Every other arm in this file leaves
        // `models_path` unwritten and takes the dialect's own `v1/models`, and
        // the stub answers the same listing whatever resource is asked for — so
        // all of them render a perfect catalogue against a build that discards
        // the key entirely.
        //
        // A gateway that lists its models somewhere else does not. A row that
        // declares a path and is asked at `v1/models` gets a 404, and the caller
        // reads `unavailable` on a provider that is up, configured correctly and
        // offering models. That is this row's own outcome — every id the
        // endpoint listed, rendered — lost to a key the user did write.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "declared-path",
                                        replying: modelsResponse(rawIDs: Self.ids))
        try endpoint.start()
        defer { endpoint.stop() }
        // Nothing like the dialect's own, so which of the two was used is legible
        // in one line of a failure rather than inferred from a status.
        let declared = "red/declared/models"
        let environment = try stage.catalogueConfigured("""
        [provider.served]
        base_url = "http://127.0.0.1:\(endpoint.port)"
        kind = "openai_compatible"
        models_path = "\(declared)"

        """)

        let answer = try catalogueAnswer(from: environment)

        #expect(endpoint.request.requestLine == "GET /\(declared) HTTP/1.1", """
        the row declared `models_path = "\(declared)"` and cowork asked \
        `\(endpoint.request.requestLine)`. A configured path silently replaced by the dialect's \
        default addresses a resource the user never named, and against a server that holds \
        nothing there the answer is a fault on a provider that is working: \
        \(endpoint.request.summary)
        """)
        let row = try #require(answer.row("served"), """
        no row for the one endpoint this station names, so nothing below is about a catalogue: \
        \(answer.raw.prefix(600))
        """)
        #expect(row.listing == "catalogue", """
        the endpoint answered and the row does not say so: \(row.raw)
        """)
        #expect(row.modelIDs == Self.ids, """
        the ids the endpoint listed are not the ids the row rendered, in that order: \
        \(row.modelIDs)
        """)
        #expect(canaryIsAbsent)
    }

//: @use-case:end catalogue.an_endpoints_own_listing_comes_back_whole
//: @use-case:catalogue.a_listing_is_never_a_claim_about_running
    @Test func `says a CLI row was never asked rather than leaving it out`() throws {
        // The third state, and it is a statement about what COWORK did — not
        // about what the CLI can do. A row left out entirely would look
        // identical to a backend that is not configured at all.
        #expect(canaryIsAbsent)
        let station = try station(serving: modelsResponse(rawIDs: Self.ids), named: "beside-a-cli")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("claude"), """
        the configured CLI row is not in the answer at all, so a caller cannot tell a backend \
        cowork did not ask from one that is not configured: \(answer.raw.prefix(600))
        """)
        #expect(row.listing == "not_queried", "\(row.raw)")
        #expect(row.modelIDs.isEmpty, """
        a row cowork never asked carries no models. Lending a CLI row a listing from anywhere \
        would be claiming a contact that never happened: \(row.raw)
        """)
        #expect(row.fault == nil, """
        `not_queried` is not a failure and takes no reason: \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end catalogue.a_listing_is_never_a_claim_about_running

//: @use-case:catalogue.a_listing_that_is_not_whole_is_never_rendered_as_a_catalogue
    // MARK: Whole, or not a catalogue at all

    // The three ways a listing stops being whole. Every arm above serves a body
    // the parser reads completely, so all of them pass against a build that
    // renders a PARTIAL listing under the word `catalogue` — which is the one
    // failure this row is named to prevent. Each arm below serves a body that
    // is not whole and asserts the consequence a caller can see: no `catalogue`
    // word, and no model lines to mistake for the endpoint's full offering.

    @Test func `a member it cannot read fails the listing rather than leaving a hole in it`()
        throws
    {
        // Two readable ids around one member with no `id` at all. A build that
        // skipped the member it could not read would render a two-model
        // `catalogue` — complete-looking, silently missing a third of what the
        // endpoint sent, and indistinguishable from an endpoint that offers two
        // models. That is a list with a hole in it called a catalogue.
        #expect(canaryIsAbsent)
        let station = try station(
            serving: httpResponse(200, "OK", body: """
            {"data":[{"id":"vendor/readable-one"},{"object":"model"},{"id":"vendor/readable-two"}]}
            """),
            named: "holed")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing != "catalogue", """
        a body with an unreadable member came back as a catalogue. Whatever it rendered, a \
        caller now believes it has seen everything this endpoint offers: \(row.raw.prefix(400))
        """)
        #expect(row.fault == "malformed_body", """
        the listing failed for `\(row.fault ?? "no reason at all")`. A member cowork cannot read \
        is a body it cannot read: \(row.raw.prefix(400))
        """)
        #expect(row.modelIDs.isEmpty, """
        \(row.modelIDs.count) model line(s) survived a listing that failed. The readable members \
        of an unreadable body are exactly the hole this rule exists to refuse — they look like a \
        complete answer and are a subset of one: \(row.modelIDs)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a body that says there are more pages is not rendered as the whole listing`()
        throws
    {
        // `has_more` is the endpoint stating, in its own body, that what it
        // sent is not all of it. This build does not follow pages, so the only
        // honest answers are "refuse it" or "follow it" — and rendering the
        // first page under `catalogue` is neither.
        #expect(canaryIsAbsent)
        let station = try station(
            serving: httpResponse(200, "OK", body: """
            {"data":[{"id":"vendor/first-page-model"}],"has_more":true}
            """),
            named: "paged")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing != "catalogue", """
        a first page was rendered as the catalogue. The body itself said there is more, and a \
        caller reading this row will never ask for it: \(row.raw.prefix(400))
        """)
        #expect(row.fault == "incomplete_listing", """
        the reason is `\(row.fault ?? "absent")`. A page cowork chose not to follow is its own \
        answer, and not the same as a body it could not read: \(row.raw.prefix(400))
        """)
        #expect(row.modelIDs.isEmpty, """
        the first page's models were rendered anyway, which is the complete-looking subset again: \
        \(row.modelIDs)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a repeated pagination key cannot talk the listing into looking whole`() throws {
        // The same rule, reached the way an attacker would rather than the way
        // a bug would. Foundation keeps the LAST of a repeated key, so a decode
        // alone reads `has_more: false` here and calls a body complete that
        // opens by saying it is not. The scan that refuses the duplicate runs
        // BEFORE the object exists, which is the only place it could work — and
        // nothing that sends a well-formed body can tell whether it is there.
        #expect(canaryIsAbsent)
        let station = try station(
            serving: httpResponse(200, "OK", body: """
            {"data":[{"id":"vendor/one-of-many"}],"has_more":true,"has_more":false}
            """),
            named: "double-keyed")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing != "catalogue", """
        a body carrying `has_more` twice — true, then false — was rendered as a complete \
        catalogue. The second occurrence decided it, so anyone who can shape the response can \
        turn a partial listing into one cowork vouches for: \(row.raw.prefix(400))
        """)
        #expect(row.fault == "malformed_body", """
        the reason is `\(row.fault ?? "absent")`. A body that says two different things about \
        its own completeness is one cowork cannot read, rather than one it disagrees with: \
        \(row.raw.prefix(400))
        """)
        #expect(row.modelIDs.isEmpty, "\(row.modelIDs)")
        #expect(canaryIsAbsent)
    }

    @Test func `counts what it rendered when the listing does not fit in one answer`() throws {
        // The count and the lines under it can only DISAGREE past the byte
        // bound. Every arm above serves three models, far inside it, where the
        // number rendered and the number offered are necessarily the same — so
        // a build that wrote the offered count above a truncated list would
        // satisfy all of them. That is the whole rule this row is named for:
        // `model-count` is written from what was SHOWN, and the comment at the
        // rendering site says so, because a caller reading a complete-looking
        // count stops paging and never learns what was cut.
        #expect(canaryIsAbsent)
        let offered = (0..<1500).map {
            "vendor-\($0)/a-model-identifier-long-enough-to-reach-the-bound-\($0)"
        }
        let station = try station(serving: modelsResponse(rawIDs: offered), named: "overflowing")
        defer { station.endpoint.stop() }

        let answer = try catalogueAnswer(from: station.environment)

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "catalogue", "\(row.raw.prefix(400))")
        // The positive control. Without it this arm silently becomes another
        // in-budget case the moment the bound moves or the ids get shorter, and
        // would then prove exactly nothing while still passing.
        #expect(row.modelIDs.count < offered.count, """
        all \(offered.count) models were rendered whole, so this arm never reached the bound it \
        exists to cross and proves nothing about a truncated answer. Offer more, or longer ids.
        """)
        #expect(!row.modelIDs.isEmpty, "a bounded answer still renders what fits: \(row.raw.prefix(400))")
        #expect(row.modelCount == row.modelIDs.count, """
        `model-count` is \(row.modelCount.map(String.init) ?? "absent") above \
        \(row.modelIDs.count) rendered `model-id` lines. Past the bound that is a caller being \
        told the page is complete when what they can see is not: \(row.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end catalogue.a_listing_that_is_not_whole_is_never_rendered_as_a_catalogue
}
