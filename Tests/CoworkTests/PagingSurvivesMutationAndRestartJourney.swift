//: @use-case:dispatch.enumeration.paging_is_stateless_and_survives_a_restart
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.paging_is_stateless_and_survives_a_restart`.
///
/// v5 of the design claimed every record present when a traversal started would
/// be returned. That was impossible as specified, for two independent reasons:
/// a record can be removed before its page is read, and a token holding only the
/// last identifier cannot preserve a set that was supposedly enumerated once —
/// after a restart the replacement process must enumerate again. So the build
/// takes the cheaper and truthful model, and this journey is where its edges are
/// held to it.
///
/// Every page below comes from its own cowork process. That is not thrift; it is
/// the claim. A cursor described as a value rather than a memory address is only
/// worth the word if the process answering page two never saw page one.
///
/// The reserved-directory case is the one that decides between two wrong
/// answers. Suppress the initialising row and the dispatch can vanish behind the
/// cursor entirely; claim the later generation and the tool is promising
/// something a stateless traversal cannot deliver. The row is returned, and what
/// it is worth is stated.
@Suite
struct PagingSurvivesMutationAndRestartJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// Six records with room between them, so a fixture can be inserted either
    /// side of any cursor without renumbering the rest.
    private static let ranks = [10, 20, 30, 40, 50, 60]

    private func plantTheTraversal() throws {
        for rank in Self.ranks {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "LIST JOURNEY: planted at \(rank)"), under: records)
        }
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
    }

    @Test func `a record inserted behind the cursor is not returned again`() throws {
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 2)
        #expect(first.identifiers == [10, 20].map(plantedIdentifier),
                "the first page is the first two in lexical order: \(first.raw)")

        // Lexically before everything already returned — the case a keyset
        // traversal cannot cover, and must therefore not pretend to.
        try plant(PlantedRecord(id: plantedIdentifier(5), task: "LIST JOURNEY: arrived late"),
                  under: records)

        let cursor = try #require(first.cursor, "the traversal ended after one page")
        let rest = everyListedIdentifier(
            try remainingListedPages(from: environment, after: cursor, maxRows: 2))

        #expect(rest == [30, 40, 50, 60].map(plantedIdentifier),
                "the rest of the traversal moved forward and only forward: \(rest)")
        #expect(!rest.contains(plantedIdentifier(5)),
                """
                    a stateless traversal that reached back behind its own cursor would \
                    return a row the caller had already been past
                    """)
    }

    @Test func `a record inserted ahead of the cursor is returned by the page that reaches it`()
        throws
    {
        // The one case that tells the model this build CHOSE from the one it
        // turned down. A snapshot traversal enumerated once at the start and
        // cannot see this record at all; a stateless keyset traversal
        // re-enumerates and must. Insertion BEHIND the cursor is tested above
        // and is the same for both, so it distinguishes nothing on its own.
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 2)
        let cursor = try #require(first.cursor, "the traversal ended after one page")

        try plant(PlantedRecord(id: plantedIdentifier(35),
                                task: "LIST JOURNEY: arrived in front of the cursor"),
                  under: records)

        let rest = everyListedIdentifier(
            try remainingListedPages(from: environment, after: cursor, maxRows: 2))

        #expect(rest == [30, 35, 40, 50, 60].map(plantedIdentifier),
                """
                    a record that appeared ahead of the cursor was not there when the page \
                    reached its position, which is the snapshot this build did not build: \(rest)
                    """)
    }

    @Test func `the same cursor presented twice answers with the same page`() throws {
        // The first thing a caller does after a dropped response, and the whole
        // motivation for the tool: ADR 016 clause 9 sends a caller who lost a
        // write to `list`, and a caller who then loses the LIST response has to
        // be able to ask again without the traversal having moved under them.
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 2)
        let cursor = try #require(first.cursor, "the traversal ended after one page")

        let once = try listedPage(from: environment, after: cursor, maxRows: 2)
        let again = try listedPage(from: environment, after: cursor, maxRows: 2)

        #expect(once.identifiers == [30, 40].map(plantedIdentifier), "\(once.raw)")
        #expect(again.identifiers == once.identifiers,
                """
                    the same cursor over an unchanged root answered differently, so a caller \
                    that lost a page cannot ask for it again: \(again.raw)
                    """)
        #expect(again.cursor == once.cursor,
                "and the continuation is the same one, so the retry rejoins the same traversal")
    }

    @Test func `a cursor past every remaining record ends the traversal rather than restarting it`()
        throws
    {
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 2)
        let cursor = try #require(first.cursor, "the traversal ended after one page")
        for rank in [30, 40, 50, 60] { try uproot(plantedIdentifier(rank), under: records) }

        let page = try listedPage(from: environment, after: cursor, maxRows: 2)

        #expect(!page.isError,
                """
                    a cursor this root minted is still a valid cursor when everything after \
                    it has gone — refusing it as `cursorInvalid` would tell a caller its token \
                    was forged: \(page.raw)
                    """)
        #expect(page.rows.isEmpty, "there is nothing after the cursor: \(page.raw)")
        #expect(page.cursor == nil,
                "and the traversal ends rather than offering to continue past the end")
        #expect(!page.identifiers.contains(plantedIdentifier(10)),
                "and it did not start again at the beginning")
    }

    @Test func `an empty records root answers with nothing and offers no continuation`() throws {
        // Nothing is planted. A cursor here is a traversal that never ends —
        // and `everyListedPage`'s cap would report that as forty pages rather
        // than as the stall it is, which is exactly why this is asserted on the
        // page itself as well.
        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)

        #expect(pages.count == 1, "an empty root took \(pages.count) pages to say so")
        let only = try #require(pages.first)
        #expect(!only.isError, "an empty root is not a fault: \(only.raw)")
        #expect(only.rows.isEmpty, "\(only.raw)")
        #expect(only.cursor == nil,
                "a cursor offered over an empty root is a loop with nothing to break it")
    }

    @Test func `a page of one row still advances`() throws {
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 1)

        #expect(first.identifiers == [plantedIdentifier(10)], "\(first.raw)")
        let cursor = try #require(first.cursor,
                                  "one row and no cursor leaves five records unreachable")
        let second = try listedPage(from: environment, after: cursor, maxRows: 1)
        #expect(second.identifiers == [plantedIdentifier(20)],
                "the smallest page a caller can ask for still moves forward: \(second.raw)")
    }

    @Test(arguments: [0, -1])
    func `a page size that cannot make progress is refused rather than answered`(rows: Int) throws {
        // Zero is the interesting one. Answered literally it returns no rows
        // and a cursor, which is the non-progressing stall the design ruled
        // out; answered leniently it returns a page the caller did not ask for,
        // which is the silent degradation ADR 016 clause 4 forbids. There is no
        // third answer, so it is refused.
        try plantTheTraversal()

        let page = try listedPage(from: try stagedEnvironment(), maxRows: rows)

        #expect(page.isError, "a page of \(rows) rows was answered rather than refused: \(page.raw)")
        #expect(page.rows.isEmpty)
        #expect(page.cursor == nil,
                "a refusal that hands out a cursor invites the caller to loop on it")
    }

    @Test func `a record removed ahead of the cursor is simply absent`() throws {
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 2)
        let cursor = try #require(first.cursor, "the traversal ended after one page")

        try uproot(plantedIdentifier(50), under: records)

        let pages = try remainingListedPages(from: environment, after: cursor, maxRows: 2)
        for page in pages {
            #expect(!page.isError,
                    "a record removed by somebody else faulted the page: \(page.raw)")
        }
        let rest = everyListedIdentifier(pages)

        #expect(first.identifiers + rest == [10, 20, 30, 40, 60].map(plantedIdentifier),
                "the removed record is absent, and nothing else moved: \(rest)")
    }

    @Test func `removing the cursor row itself does not restart the traversal`() throws {
        try plantTheTraversal()
        let environment = try stagedEnvironment()

        let first = try listedPage(from: environment, maxRows: 2)
        let cursor = try #require(first.cursor, "the traversal ended after one page")
        // The row the cursor names. A traversal that resolves its position by
        // finding that record has nothing to find.
        try uproot(plantedIdentifier(20), under: records)

        let second = try listedPage(from: environment, after: cursor, maxRows: 2)

        #expect(!second.isError, "the page faulted rather than continuing: \(second.raw)")
        #expect(second.identifiers == [30, 40].map(plantedIdentifier),
                """
                    the traversal carried on from where the cursor said, rather than \
                    starting again or stopping: \(second.raw)
                    """)
    }

    @Test func `a reserved directory is returned as initialising rather than skipped`() throws {
        try plantTheTraversal()
        let environment = try stagedEnvironment()
        // Reserved and not yet recorded: the window ADR 021 clause 3 leaves
        // between minting an identifier and installing its record.
        try reserve(plantedIdentifier(15), under: records)

        let first = try listedPage(from: environment, maxRows: 2)
        #expect(first.identifiers == [10, 15].map(plantedIdentifier),
                "a reserved directory is part of the order, not a gap in it: \(first.raw)")
        #expect(first.row(plantedIdentifier(15))?["error"] == "initialising",
                """
                    carrying whatever is established, and never suppressed — suppressing it \
                    is how a dispatch vanishes behind the cursor entirely
                    """)

        // Installed after the cursor has passed its position.
        try plant(PlantedRecord(id: plantedIdentifier(15),
                                task: "LIST JOURNEY: installed after the cursor passed"),
                  under: records)

        let cursor = try #require(first.cursor, "the traversal ended after one page")
        let rest = everyListedIdentifier(
            try remainingListedPages(from: environment, after: cursor, maxRows: 2))
        #expect(!rest.contains(plantedIdentifier(15)),
                "the later generation does not reappear in a traversal that has gone past it")

        let afterwards = try listedPage(from: environment, maxRows: 20)
        #expect(afterwards.row(plantedIdentifier(15))?["state"] == "succeeded",
                "and a fresh traversal reads it — which is what the caller is told to do")
    }

    @Test func `the server can be killed and restarted between every pair of pages`() throws {
        try plantTheTraversal()

        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)
        let returned = everyListedIdentifier(pages)

        #expect(pages.count == 3, "six records, two a page, three pages")
        #expect(returned == Self.ranks.map(plantedIdentifier),
                """
                    every page came from a process that had never seen the one before it, \
                    and the traversal still completed: \(returned)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.paging_is_stateless_and_survives_a_restart
