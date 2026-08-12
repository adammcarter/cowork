//: @use-case:catalogue.an_endpoints_own_listing_comes_back_whole
//: @use-case:end catalogue.an_endpoints_own_listing_comes_back_whole
//: @use-case:catalogue.a_listing_is_never_a_claim_about_running
//: @use-case:end catalogue.a_listing_is_never_a_claim_about_running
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
}
