//: @use-case:dispatch.enumeration.a_damaged_record_answers_a_filter_with_unknown
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_damaged_record_answers_a_filter_with_unknown`.
///
/// A damaged record has no answer to a filter, and membership is neither true
/// nor false — it is UNKNOWN, the repo's oldest invariant applied to a new
/// question. The evaluator is three-valued: any predicate known false
/// excludes; all true is an ordinary row; no false plus at least one unknown
/// is included and TAGGED, `filter-membership: unknown` with
/// `filter-unknown-fields` naming exactly the requested predicates that could
/// not be answered. The one predicate that is ALWAYS decidable is `id`,
/// because it comes from the directory name, validated before a candidate
/// exists — so an id mismatch excludes a damaged candidate outright, and an
/// id-only match returns the damage row as a CONFIRMED match.
@Suite
struct ADamagedRecordAnswersWithUnknownJourney {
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

    /// A healthy match, every damage variety, and a healthy non-match.
    private func plantTheMenagerie() throws -> (match: String, undecodable: String,
                                                unreadable: String, initialising: String,
                                                nonMatch: String) {
        let match = plantedIdentifier(1)
        try plant(PlantedRecord(id: match, task: "FILTER JOURNEY: fix the auth flow"),
                  under: records)
        let undecodable = plantedIdentifier(2)
        try plantUndecodable(undecodable, under: records, errorBytes: 64)
        let unreadable = plantedIdentifier(3)
        try plantUnreadable(unreadable, under: records)
        let initialising = plantedIdentifier(4)
        try reserve(initialising, under: records)
        let nonMatch = plantedIdentifier(5)
        try plant(PlantedRecord(id: nonMatch, task: "FILTER JOURNEY: port the parser"),
                  under: records)
        return (match, undecodable, unreadable, initialising, nonMatch)
    }

    @Test func `includes a damaged candidate as unknown rather than deciding`() throws {
        let planted = try plantTheMenagerie()

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["task": "auth"])

        #expect(page.identifiers == [planted.match, planted.undecodable,
                                     planted.unreadable, planted.initialising],
                """
                    the confirmed match plus every candidate whose task could not be \
                    read — excluding them could hide the very dispatch somebody is \
                    recovering; the definite non-match alone is excluded: \(page.raw)
                    """)

        let confirmed = try #require(page.row(planted.match))
        #expect(confirmed["filter-membership"] == nil,
                "an established match carries no marker: \(page.raw)")

        for damaged in [planted.undecodable, planted.unreadable, planted.initialising] {
            let row = try #require(page.row(damaged), "\(damaged) vanished: \(page.raw)")
            #expect(row["filter-membership"] == "unknown",
                    "\(damaged): included and tagged, neither silence nor a false claim")
            #expect(row["filter-unknown-fields"] == "task",
                    "\(damaged): exactly the requested predicate that had no answer")
            #expect(row["error"] != nil && row["detail"] != nil,
                    """
                        \(damaged): the damage facts and the membership facts are \
                        different questions and BOTH lines stay — what broke, and what \
                        that meant for this query: \(page.raw)
                        """)
        }
        // The wire spelling itself, pinned raw so no lenient parser can pass
        // a different grammar.
        #expect(page.raw.contains("filter-membership: unknown"),
                "the exact line, exactly: \(page.raw)")
        #expect(page.raw.contains("filter-unknown-fields: task"),
                "the exact line, exactly: \(page.raw)")
    }

    @Test func `names only the requested predicates it could not answer`() throws {
        let planted = try plantTheMenagerie()
        let environment = try stagedEnvironment()

        // One predicate requested: one field named, whatever else the damage
        // took with it.
        let stateOnly = try filteredListedPage(from: environment,
                                               filter: ["state": "succeeded"])
        let single = try #require(stateOnly.row(planted.undecodable), "\(stateOnly.raw)")
        #expect(single["filter-unknown-fields"] == "state",
                """
                    the record's task and workspace are unreadable too, and NEITHER is \
                    named — nobody asked about them: \(stateOnly.raw)
                    """)

        // Three requested: three named, once each, in the frozen canonical
        // field order — id, state, backend, task, workspace — never the order
        // the arguments arrived in.
        let three = try filteredListedPage(
            from: environment,
            filter: ["task": "auth", "state": "succeeded", "backend": "list_journey_planted"])
        let multi = try #require(three.row(planted.undecodable), "\(three.raw)")
        #expect(multi["filter-unknown-fields"] == "state,backend,task",
                "deterministic canonical order, duplicate-free: \(three.raw)")
    }

    @Test func `answers an id match on a damaged record as confirmed`() throws {
        let planted = try plantTheMenagerie()

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["id": planted.undecodable])

        #expect(page.identifiers == [planted.undecodable],
                """
                    the id comes from the validated directory name and is ALWAYS \
                    decidable — an id-only question has a definite answer even for a \
                    record nothing can decode: \(page.raw)
                    """)
        let row = try #require(page.row(planted.undecodable))
        #expect(row["filter-membership"] == nil,
                "id-only match: confirmed, not unknown: \(page.raw)")
        #expect(row["error"] == "undecodable",
                "and it is still honestly a damage row: \(page.raw)")
    }

    @Test func `excludes a damaged candidate whose id cannot match`() throws {
        let planted = try plantTheMenagerie()

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["id": planted.match, "task": "auth"])

        #expect(page.identifiers == [planted.match],
                """
                    known false dominates unknown: every damaged candidate has a \
                    DEFINITELY mismatching id, so none is surfaced as unknown — an \
                    unknown that survives a false is a claim cowork never established: \
                    \(page.raw)
                    """)
    }

    @Test func `conjoins a decided id with an undecidable predicate as unknown`() throws {
        let planted = try plantTheMenagerie()

        let page = try filteredListedPage(
            from: try stagedEnvironment(),
            filter: ["id": planted.undecodable, "task": "auth"])

        #expect(page.identifiers == [planted.undecodable],
                "id true AND task unknown: no false, one unknown — included: \(page.raw)")
        let row = try #require(page.row(planted.undecodable))
        #expect(row["filter-membership"] == "unknown", "\(page.raw)")
        #expect(row["filter-unknown-fields"] == "task",
                "the id was DECIDED, so only the task is named: \(page.raw)")
    }

    @Test func `pages an all damaged root without deadlock`() throws {
        // Every candidate unknown: the traversal degenerates into the
        // unfiltered case — row and byte budgets govern, every row is tagged,
        // and an unknown row is progress only once APPENDED, which is what
        // keeps the two budgets from fighting.
        for rank in 1...30 {
            try plantUndecodable(plantedIdentifier(rank), under: records, errorBytes: 64)
        }

        let pages = try everyFilteredListedPage(from: try stagedEnvironment(),
                                                filter: ["task": "auth"], maxRows: 5)

        #expect(pages.allSatisfy { !$0.isError },
                "an all-damaged root is not an error: \(pages.last?.raw ?? "")")
        #expect(pages.last?.cursor == nil,
                "the traversal ENDED — no stall, no budget deadlock")
        let returned = pages.flatMap(\.identifiers)
        #expect(returned == (1...30).map(plantedIdentifier),
                "every candidate, once each, in order: \(returned)")
        for page in pages where !page.rows.isEmpty {
            #expect(page.rows.allSatisfy { $0["filter-membership"] == "unknown" },
                    "every appended row is tagged: \(page.raw)")
            #expect(page.advanced == page.rows.count,
                    """
                        an unknown row is crossed only by being appended, so this page's \
                        progress is exactly its rows: \(page.raw)
                        """)
        }
    }
}
//: @use-case:end dispatch.enumeration.a_damaged_record_answers_a_filter_with_unknown
