//: @use-case:dispatch.resources.the_listing_is_bounded_and_says_what_it_left_out
import Foundation
import Testing

/// The journey for `dispatch.resources.the_listing_is_bounded_and_says_what_it_left_out`.
///
/// A records root is a machine's whole history of work: `dispatch_list` has a
/// required scope, seven filters, a row cap and a byte budget because listing it
/// whole is not an answer anybody can use. `resources/list` has none of those —
/// its only parameter is a cursor — so the bound has to be cowork's decision and
/// the CURSOR has to be how it says what it left out.
///
/// ```
///   resources/list            one bounded page + nextCursor when more remain
///                             ONLY transcripts that sealed. a live worker has
///                             nothing readable behind its address yet.
///
///   resources/templates/list  the address grammar, once, for everything the
///                             page did not carry — which on a busy machine is
///                             almost all of it
/// ```
///
/// The template is not decoration. A caller holding an identifier from
/// `dispatch_start` must be able to build the address without a round trip, or
/// the whole point of the surface — reading a transcript without spending a tool
/// call — is lost.
@Suite(.serialized)
struct TheTranscriptListingIsBoundedAndHonestJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func station(_ name: String) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, """
                printf 'LISTED-JOURNEY: what this worker said\\n'
                printf 'LISTED-JOURNEY: and on the other channel\\n' >&2
                """))
                + sealedCeiling(67_108_864))
    }

    @Test func `a sealed transcript is listed under both its channels`() throws {
        let environment = try station("listed")
        let ran = try ranInOrder(3, to: "listed", in: environment)

        let listed = try listResources(from: environment)
        #expect(listed.error == nil, "the listing was refused: \(listed.summary)")

        for id in ran {
            #expect(listed.uris.contains(transcriptAddress(id, "stdout")), """
            \(id)'s stdout is missing from the listing: \(listed.summary)
            """)
            #expect(listed.uris.contains(transcriptAddress(id, "stderr")), """
            \(id)'s stderr is missing — a channel a worker used and one it did not are \
            both readable, and only a read can say which: \(listed.summary)
            """)
        }
        #expect(Set(listed.uris).count == listed.uris.count, """
        the listing repeats an address: \(listed.summary)
        """)
        // Every address it published must actually resolve. A listing that
        // names things it cannot serve is worse than a short one.
        for uri in listed.uris.prefix(6) {
            let read = try readResource(from: environment, uri: uri)
            #expect(read.error == nil, "the listing published `\(uri)` and it does not read")
        }
    }

    @Test func `a worker that has not sealed is not listed, and its address still exists`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("slow", running: try stage.script("slow", "sleep 20\n"))
                + sealedCeiling(67_108_864))
        let replies = try converse([
            { _ in .initialize }, { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch",
                          "task": "LISTED-JOURNEY: still going",
                          "backend": "slow", "workspace": NSNull()]) },
            { _ in .request(id: 3, method: "resources/list", params: [:]) },
            { replies in .call(id: 4, "dispatch_cancel", ["id": minted(replies, at: 2)]) },
        ], environment: environment)
        let id = minted(replies, at: 2)
        let listed = ResourceListing(replies[3])

        #expect(!listed.uris.contains(transcriptAddress(id, "stdout")), """
        a live worker's transcript was published as readable, and there is nothing behind \
        the address yet: \(listed.summary)
        """)
    }

    @Test func `the templates teach the address a caller has to build`() throws {
        let environment = try station("templated")
        let templates = try listResourceTemplates(from: environment)

        let template = try #require(templates.first, """
        no resource template is served, so a caller holding an identifier has no way to \
        build its address without a round trip — which is the whole point of the surface.
        """)
        let grammar = try #require(template["uriTemplate"] as? String)
        #expect(grammar == "cowork://dispatch/{id}/{channel}", """
        the template's grammar is not the address this build serves: \(grammar)
        """)
        let description = (template["description"] as? String) ?? ""
        // What a caller cannot work out from the grammar alone, and each of
        // these is a fact a reader would otherwise get wrong.
        for owed in ["stdout", "stderr", "dispatch_output", "purged"] {
            #expect(description.contains(owed), """
            the template does not tell a caller about `\(owed)`: \(description)
            """)
        }
    }

    @Test func `a listing cursor is honoured and resumes where it stopped`() throws {
        // The bound itself is proved against a synthetic root in
        // `ATranscriptListingIsBoundedTests` — planting a hundred real workers
        // here would be a journey about process spawning. What the WIRE has to
        // prove is that a cursor cowork mints is one cowork accepts, and that
        // resuming under it neither repeats nor skips.
        let environment = try station("cursored")
        _ = try ranInOrder(3, to: "cursored", in: environment)

        let first = try listResources(from: environment)
        guard let cursor = first.nextCursor else {
            // Under the bound, which is the ordinary case for three dispatches:
            // then a cursor's ABSENCE is the claim, and it is the same claim
            // `dispatch_list` and `dispatch_output` make.
            #expect(first.uris.count == 6, """
            a listing with no continuation must have carried everything: \(first.summary)
            """)
            return
        }
        let second = try listResources(from: environment, after: cursor)
        #expect(Set(first.uris).isDisjoint(with: Set(second.uris)), """
        the second page repeats addresses the first already carried: \(second.summary)
        """)
    }

    @Test func `a cursor cowork did not mint is refused rather than followed`() throws {
        let environment = try station("forged")
        _ = try ranInOrder(1, to: "forged", in: environment)

        for forged in ["not-a-cursor", "", "d_00000000-0000-4000-8000-000000000000"] {
            let listed = try listResources(from: environment, after: forged)
            #expect(listed.error != nil, """
            `\(forged)` was read as a position. A continuation that is quietly restarted at \
            the beginning, or quietly followed to wherever it happens to point, is a \
            silent answer to a caller who asked something else: \(listed.summary)
            """)
        }
    }
}
//: @use-case:end dispatch.resources.the_listing_is_bounded_and_says_what_it_left_out
