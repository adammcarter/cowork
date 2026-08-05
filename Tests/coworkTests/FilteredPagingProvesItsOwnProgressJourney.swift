//: @use-case:dispatch.enumeration.filtered_paging_proves_its_own_progress
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.filtered_paging_proves_its_own_progress`.
///
/// The heart of the slice: a filtered page may legitimately return ZERO rows
/// WITH a cursor — the shape v6 forbade — but only as PROVABLE progress. The
/// page carries `advanced-this-page`, the count of candidates the cursor
/// actually CROSSED: a definitively false candidate discarded and passed, or a
/// row appended. A candidate merely examined — decoded, evaluated, and left
/// before the cursor because its row did not fit — is NOT advanced, because a
/// count that included it would assert progress that had not happened.
///
/// The examination budget bounds decoding and evaluation, NOT enumeration or
/// sorting — so a large no-match root is crossed a bounded slice per call, and
/// the flood fixture below assumes the budget is set WELL below its 1200
/// candidates; a green build whose budget exceeds that has effectively
/// unbounded the scan and should fail here.
@Suite
struct FilteredPagingProvesItsOwnProgressJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("filter_journey_talker",
                          running: try stage.script("talker", "printf 'FILTER JOURNEY: spoke\\n'")))
    }

    @Test func `speaks the progress vocabulary on the wire`() throws {
        for rank in 1...3 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: auth \(rank)"), under: records)
        }
        try plant(PlantedRecord(id: plantedIdentifier(4),
                                task: "FILTER JOURNEY: parser"), under: records)

        let first = try filteredListedPage(from: try stagedEnvironment(),
                                           filter: ["task": "auth"], maxRows: 2)

        #expect(first.raw.contains("advanced-this-page: "),
                "the exact field, spelled exactly: \(first.raw)")
        let advanced = try #require(first.advanced,
                                    "a filtered page carries its progress count: \(first.raw)")
        #expect(advanced == 2, "two matching candidates crossed by appending: \(first.raw)")
        #expect(first.cursor != nil, "more remain: \(first.raw)")

        let rest = try everyFilteredListedPage(from: try stagedEnvironment(),
                                               filter: ["task": "auth"], maxRows: 2)
        #expect(rest.last?.cursor == nil,
                "the traversal's end is still the cursor's absence: \(rest.last?.raw ?? "")")
    }

    @Test func `crosses nonmatching candidates and says so`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "FILTER JOURNEY: auth first"), under: records)
        for rank in 2...6 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: unrelated \(rank)"), under: records)
        }
        try plant(PlantedRecord(id: plantedIdentifier(7),
                                task: "FILTER JOURNEY: auth last"), under: records)
        let environment = try stagedEnvironment()

        let first = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                           maxRows: 1)
        #expect(first.identifiers == [plantedIdentifier(1)], "\(first.raw)")
        #expect(first.advanced == 1,
                "one candidate crossed — the row cap stopped the walk before the rest: \(first.raw)")
        let cursor = try #require(first.cursor, "\(first.raw)")

        let second = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                            after: cursor, maxRows: 1)
        #expect(second.identifiers == [plantedIdentifier(7)], "\(second.raw)")
        #expect(second.advanced == 6,
                """
                    five definite non-matches discarded AND crossed, plus one match \
                    appended: examination that ends behind the cursor is progress and \
                    is counted: \(second.raw)
                    """)
    }

    @Test func `returns an empty page with a cursor only as provable progress`() throws {
        // 1200 candidates that definitively do not match, then one that does.
        // The examination budget must stop a call long before the end — a page
        // of zero rows WITH a cursor and a positive count, which is exactly
        // the shape v6 forbade and this slice re-permits as observable
        // progress.
        for rank in 1...1200 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: chaff \(rank)"), under: records)
        }
        try plant(PlantedRecord(id: plantedIdentifier(1201),
                                task: "FILTER JOURNEY: the one auth needle"), under: records)
        let environment = try stagedEnvironment()

        let first = try filteredListedPage(from: environment, filter: ["task": "auth"])
        #expect(first.rows.isEmpty,
                """
                    the first call crossed only chaff — a page that reached the 1201st \
                    candidate decoded 1200 records in one call, and the examination \
                    budget is not a budget: \(first.raw.prefix(300))
                    """)
        let cursor = try #require(first.cursor,
                                  "zero rows mid-traversal MUST carry a continuation: \(first.raw)")
        let advanced = try #require(first.advanced, "\(first.raw)")
        #expect(advanced > 0,
                "an empty page with a cursor is distinguishable from the old stall: \(first.raw)")
        #expect(cursor != first.raw, "sanity: the cursor is a token, not the page")

        // Every continuation strictly advances, and the walk finds the needle
        // and ends — finite termination over an unchanged root.
        let pages = try everyFilteredListedPage(from: environment, filter: ["task": "auth"])
        #expect(pages.flatMap(\.identifiers) == [plantedIdentifier(1201)],
                "the whole traversal returns exactly the one match: \(pages.count) pages")
        #expect(pages.last?.cursor == nil, "and terminates")
        for page in pages.dropLast() {
            #expect((page.advanced ?? 0) > 0,
                    "every page carrying a cursor proves it moved: \(page.raw.prefix(200))")
        }

        // The same flood with a needle nothing carries: the FINAL page has
        // zero rows, NO cursor, and a page-local count for its own last slice.
        let noMatch = try everyFilteredListedPage(from: environment,
                                                  filter: ["task": "matches nothing at all"])
        let last = try #require(noMatch.last)
        #expect(last.rows.isEmpty && last.cursor == nil,
                "an exhausted no-match traversal ends honestly empty: \(last.raw)")
        #expect((last.advanced ?? -1) >= 0 && (last.advanced ?? 0) <= 1201,
                "the count is page-local, never the traversal total: \(last.raw)")
    }

    @Test func `leaves an unfitted matching row before the cursor`() throws {
        // Twelve maximum rows, every one matching: the page BYTE budget stops
        // each page after a handful, and the candidate that was decoded and
        // evaluated but did not fit stays BEFORE the cursor — uncounted,
        // unreturned, and first on the next page. Every id arrives exactly
        // once or the accounting cheated somewhere.
        for rank in 1...12 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    backend: String(repeating: "\\", count: 4096),
                                    task: "FILTER JOURNEY auth "
                                        + String(repeating: "\u{1B}", count: 4000),
                                    workspacePath: "/"
                                        + String(repeating: "\u{1B}", count: 1022)),
                      under: records)
        }
        let environment = try stagedEnvironment()

        let pages = try everyFilteredListedPage(from: environment, filter: ["task": "auth"])

        #expect(pages.count > 1,
                "twelve maximum rows cannot be one page, or the byte budget died: \(pages.count)")
        #expect(pages.flatMap(\.identifiers) == (1...12).map(plantedIdentifier),
                """
                    every row exactly once, in order, across the page cuts — no gap where \
                    an unfitted row was crossed, no duplicate where one was returned \
                    twice: \(pages.flatMap(\.identifiers))
                    """)
        for page in pages where !page.rows.isEmpty {
            #expect(page.advanced == page.rows.count,
                    """
                        every candidate here matches, so crossings are exactly \
                        appends — a count above the row count charged the unfitted \
                        candidate as progress: \(page.raw.prefix(200))
                        """)
        }
        // And the maximum row that fell at a page boundary opens the next
        // page rather than stalling it.
        let first = try #require(pages.first)
        #expect(!first.rows.isEmpty,
                "a maximum row first on a fresh page always fits: \(first.raw.prefix(200))")
    }

    @Test func `stops at the row cap with the cursor where it says`() throws {
        for rank in 1...5 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: auth \(rank)"), under: records)
        }

        let pages = try everyFilteredListedPage(from: try stagedEnvironment(),
                                                filter: ["task": "auth"], maxRows: 2)

        #expect(pages.map(\.identifiers) == [[plantedIdentifier(1), plantedIdentifier(2)],
                                             [plantedIdentifier(3), plantedIdentifier(4)],
                                             [plantedIdentifier(5)]],
                "the row cap cuts exactly where it says: \(pages.map(\.identifiers))")
        #expect(pages.map(\.advanced) == [2, 2, 1],
                "and each page's progress is its own crossings: \(pages.map(\.advanced))")
        #expect(pages.dropLast().allSatisfy { $0.cursor != nil } && pages.last?.cursor == nil,
                "cursors exactly while more remain")
    }

    @Test func `counts only its own page under mutation`() throws {
        for rank in [1, 3, 5, 7, 9, 11] {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: auth \(rank)"), under: records)
        }
        let environment = try stagedEnvironment()

        let first = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                           maxRows: 2)
        #expect(first.identifiers == [plantedIdentifier(1), plantedIdentifier(3)],
                "\(first.raw)")
        let cursor = try #require(first.cursor, "\(first.raw)")

        // The store moves between pages: one match ahead of the cursor is
        // uprooted, one non-match is inserted where the cursor will cross it.
        try uproot(plantedIdentifier(5), under: records)
        try plant(PlantedRecord(id: plantedIdentifier(6),
                                task: "FILTER JOURNEY: inserted chaff"), under: records)

        let second = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                            after: cursor, maxRows: 2)
        #expect(second.identifiers == [plantedIdentifier(7), plantedIdentifier(9)],
                """
                    the vanished record is simply absent and the inserted one is \
                    crossed as a non-match — weak consistency, exactly as documented: \
                    \(second.raw)
                    """)
        #expect(second.advanced == 3,
                """
                    one inserted non-match discarded plus two matches appended, and \
                    NOTHING for the uprooted candidate or for the first page — the \
                    count is page-local evidence, never a history: \(second.raw)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.filtered_paging_proves_its_own_progress
