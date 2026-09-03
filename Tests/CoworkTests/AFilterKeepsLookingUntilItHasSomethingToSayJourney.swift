//: @use-case:dispatch.enumeration.a_filter_keeps_looking_until_it_has_something_to_say
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_filter_keeps_looking_until_it_has_something_to_say`.
///
/// The defect this journey exists for, measured on a real store: an agent asked
/// what was running over 1,263 records and got `dispatches: []` with a cursor.
/// Three workers were running; they were on page two. The walk is ordered
/// lexically over identifier bytes, which is effectively random with respect to
/// time, so a handful of matches scattered through a large store fall well past
/// any small examination stop — and an empty first page is read by every reader
/// as "nothing is running".
///
/// The rule now: a filtered call keeps examining until it has something to say.
/// A page ends on the row cap, the byte budget, the candidates running out, or
/// a per-call examination CEILING far above any real store. Zero rows with a
/// cursor is what the ceiling looks like, and the page says so in words —
/// `matched`, `examined` and `more-remain` — so the empty page cannot be
/// mistaken for an empty store.
///
/// Fixtures are PLANTED: what is under test is what the reader does with what
/// is on disk, so nothing here starts a worker and nothing here can touch the
/// canary.
@Suite
struct AFilterKeepsLookingUntilItHasSomethingToSayJourney {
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

    /// A record that is running now — the answer to "what is running?".
    private func plantRunning(_ rank: Int) throws -> String {
        let id = plantedIdentifier(rank)
        try plant(PlantedRecord(id: id, task: "FILTER JOURNEY: running work \(rank)",
                                state: "running", verdictState: nil, verdictStrength: nil,
                                containment: "pending", settlement: "pending"),
                  under: records)
        return id
    }

    /// A record that finished long ago — the history a live question has to be
    /// carried past rather than stopped by.
    private func plantHistory(_ rank: Int) throws {
        try plant(PlantedRecord(id: plantedIdentifier(rank),
                                task: "FILTER JOURNEY: finished work \(rank)"),
                  under: records)
    }

    @Test func `finds the running work on the first page of a store full of history`() throws {
        // A thousand finished records with three running ones scattered deep
        // into the lexical order — every match past the 256th candidate, which
        // is where the shipped examination budget stopped and answered "[]".
        let running = [700, 851, 999]
        for rank in 1...1000 where !running.contains(rank) {
            try plantHistory(rank)
        }
        let expected = try running.map { try plantRunning($0) }

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["state": "running"])

        #expect(!page.isError, "a state filter was refused: \(page.raw)")
        #expect(page.identifiers == expected,
                """
                    all three running workers on page ONE — an empty first page over a \
                    store this size is the defect, whatever cursor it carries: \
                    \(page.identifiers)
                    """)
        #expect(page.matched == 3, "and the page says how many it matched: \(page.raw.prefix(400))")
        let examined = try #require(page.examined, "\(page.raw.prefix(400))")
        #expect(examined > 256,
                """
                    the call examined past the old stop rather than giving up at it: \
                    examined \(examined)
                    """)
        #expect(page.cursor == nil && page.moreRemain == false,
                "a thousand records is one call's work, so the traversal ends here: \(page.raw.prefix(400))")
    }

    @Test func `an empty page says what it looked at`() throws {
        // The same store, and a question nothing answers. The page has to be
        // readable as "I looked at all of it and nothing matched", never as a
        // bare `dispatches: []`.
        for rank in 1...600 { try plantHistory(rank) }

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["state": "running"])

        #expect(page.rows.isEmpty, "nothing here is running: \(page.raw.prefix(400))")
        #expect(page.matched == 0, "and the page states the zero rather than implying it: \(page.raw)")
        let examined = try #require(page.examined, "\(page.raw)")
        #expect(examined >= 600,
                "it examined the whole store before answering: examined \(examined)")
        #expect(page.cursor == nil && page.moreRemain == false,
                "a genuinely exhausted no-match traversal ends with no cursor: \(page.raw)")
    }

    @Test func `states its search in the structured content as well as the text`() throws {
        _ = try plantRunning(1)
        for rank in 2...5 { try plantHistory(rank) }

        let reply = try #require(
            try ask([.initialize, .initialized,
                     .call(id: 2, "dispatch_list", ["scope": "global", "state": "running"])],
                    environment: try stagedEnvironment())[2])
        let structured = try #require(reply["structuredContent"] as? [String: Any],
                                      "a filtered page owes a caller data, not only text: \(reply.text)")

        #expect(structured["matched"] as? Int == 1, "\(structured)")
        #expect((structured["examined"] as? Int ?? 0) >= 5, "\(structured)")
        #expect(structured["more-remain"] as? Bool == false, "\(structured)")
        #expect(structured["advanced-this-page"] as? Int != nil, "\(structured)")
        // The two views are two spellings of ONE value: a field in the data and
        // absent from the text (or the other way round) is the disagreement the
        // Answer type exists to make impossible.
        let page = ListedPage(reply)
        #expect(page.matched == 1 && page.examined != nil && page.moreRemain == false,
                "the text says the same as the data: \(page.raw)")
    }
}
//: @use-case:end dispatch.enumeration.a_filter_keeps_looking_until_it_has_something_to_say
