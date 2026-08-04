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
