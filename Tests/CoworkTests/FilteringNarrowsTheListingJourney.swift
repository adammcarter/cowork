//: @use-case:dispatch.enumeration.a_filter_narrows_the_listing_to_what_matches
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_filter_narrows_the_listing_to_what_matches`.
///
/// The 2026-08-05 list-filtering design (v4, BUILDABLE): `list` narrows by any
/// column a row already carries — `id`, `state`, `backend`, `task`,
/// `workspace`, `tag` — with the operator table FROZEN per field (round 1 finding 4):
/// exact for `id`, exact over a closed vocabulary for `state`, exact over an
/// open one for `backend`, canonical caseless CONTAINS for `task`, and exact
/// with explicit null semantics for `workspace`. Several filters AND together,
/// and no match is an honest empty page.
///
/// Fixtures are PLANTED because what is under test is what the reader does
/// with what is on disk; nothing here needs a worker, so nothing here can
/// touch the canary.
@Suite
struct FilteringNarrowsTheListingJourney {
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

    /// Three records whose fields make each filter's answer distinguishable;
    /// the first two deliberately share one tag, which is the grouping this
    /// journey needs the new predicate and catalogue to prove.
    private func plantThreeDistinctRecords() throws -> (auth: String, refactor: String,
                                                        parser: String) {
        let auth = plantedIdentifier(1)
        try plant(PlantedRecord(id: auth, backend: "courier_a",
                                task: "FILTER JOURNEY: fix the flaky auth test",
                                tags: ["Card #296", "Collision"],
                                workspacePath: "/tmp/filter-journey/app",
                                state: "running", verdictState: nil, verdictStrength: nil,
                                containment: "pending", settlement: "pending"),
                  under: records)
        let refactor = plantedIdentifier(2)
        try plant(PlantedRecord(id: refactor, backend: "courier_b",
                                task: "FILTER JOURNEY: AUTH middleware refactor",
                                tags: ["Card #296"],
                                state: "running", verdictState: nil, verdictStrength: nil,
                                containment: "pending", settlement: "pending"),
                  under: records)
        let parser = plantedIdentifier(3)
        try plant(PlantedRecord(id: parser, backend: "courier_a",
                                task: "FILTER JOURNEY: port the parser",
                                workspacePath: "/tmp/filter-journey/lib",
                                state: "failed", verdictState: "failed"),
                  under: records)
        return (auth, refactor, parser)
    }

    @Test func `narrows by each declared column to exactly the matching records`() throws {
        let planted = try plantThreeDistinctRecords()
        let environment = try stagedEnvironment()

        let byState = try filteredListedPage(from: environment, filter: ["state": "running"])
        #expect(!byState.isError, "a state filter was refused: \(byState.raw)")
        #expect(byState.identifiers == [planted.auth, planted.refactor],
                "state: running is exactly the two live grouped records: \(byState.raw)")

        let byBackend = try filteredListedPage(from: environment, filter: ["backend": "courier_a"])
        #expect(byBackend.identifiers == [planted.auth, planted.parser],
                "backend: courier_a is exactly the two courier_a records: \(byBackend.raw)")

        let byTask = try filteredListedPage(from: environment, filter: ["task": "auth"])
        #expect(byTask.identifiers == [planted.auth, planted.refactor],
                """
                    task: auth is a caseless CONTAINS — `auth` and `AUTH` both, \
                    the parser not: \(byTask.raw)
                    """)

        let byWorkspace = try filteredListedPage(
            from: environment, filter: ["workspace": "/tmp/filter-journey/app"])
        #expect(byWorkspace.identifiers == [planted.auth],
                "workspace is exact against the persisted path: \(byWorkspace.raw)")

        let byIdentifier = try filteredListedPage(from: environment,
                                                  filter: ["id": planted.refactor])
        #expect(byIdentifier.identifiers == [planted.refactor],
                "id is exact, and one tool answers every shape of the question: \(byIdentifier.raw)")

        let byTag = try filteredListedPage(from: environment, filter: ["tag": "Card #296"])
        #expect(byTag.identifiers == [planted.auth, planted.refactor],
                "an exact tag groups every live worker carrying it: \(byTag.raw)")
    }

    @Test func `ands several filters together`() throws {
        let planted = try plantThreeDistinctRecords()
        let environment = try stagedEnvironment()

        let pair = try filteredListedPage(
            from: environment, filter: ["backend": "courier_a", "state": "failed"])
        #expect(pair.identifiers == [planted.parser],
                "backend AND state means both: \(pair.raw)")

        let taskAndBackend = try filteredListedPage(
            from: environment, filter: ["task": "auth", "backend": "courier_b"])
        #expect(taskAndBackend.identifiers == [planted.refactor],
                "task AND backend means both: \(taskAndBackend.raw)")

        let three = try filteredListedPage(
            from: environment,
            filter: ["backend": "courier_a", "state": "running", "task": "flaky"])
        #expect(three.identifiers == [planted.auth],
                "three predicates conjoin: \(three.raw)")

        let everyField = try filteredListedPage(
            from: environment,
            filter: ["id": planted.auth, "state": "running", "backend": "courier_a",
                     "task": "flaky auth", "workspace": "/tmp/filter-journey/app",
                     "tag": "Collision"])
        #expect(everyField.identifiers == [planted.auth],
                "all six predicates conjoin over the record they all describe: \(everyField.raw)")

        let contradiction = try filteredListedPage(
            from: environment, filter: ["backend": "courier_b", "state": "failed"])
        #expect(!contradiction.isError && contradiction.rows.isEmpty,
                "a conjunction nothing satisfies is an honest empty answer: \(contradiction.raw)")
    }

    @Test func `answers no match with an honest empty page and no cursor`() throws {
        _ = try plantThreeDistinctRecords()
        let environment = try stagedEnvironment()

        // `cancelled` is inside the closed vocabulary; no record is in it.
        let page = try filteredListedPage(from: environment, filter: ["state": "cancelled"])

        #expect(!page.isError,
                "a valid filter that matches nothing is not an error: \(page.raw)")
        #expect(page.rows.isEmpty, "zero rows: \(page.raw)")
        #expect(page.cursor == nil,
                "the traversal is exhausted, so no cursor — the same answer an empty store gives")
    }

    @Test func `leaves ordinary matched rows untagged`() throws {
        _ = try plantThreeDistinctRecords()
        let environment = try stagedEnvironment()

        let page = try filteredListedPage(from: environment, filter: ["task": "auth"])

        #expect(!page.rows.isEmpty, "the fixture matched nothing: \(page.raw)")
        for row in page.rows {
            #expect(row["filter-membership"] == nil,
                    """
                        a fully established match carries no membership marker — an empty \
                        or decorative one is misleading: \(page.raw)
                        """)
            #expect(row["filter-unknown-fields"] == nil,
                    "no unknown fields on a row every predicate was decided for: \(page.raw)")
        }
        #expect(!page.raw.contains("filter-membership"),
                "the marker appears nowhere on a page of ordinary matches: \(page.raw)")
    }

    @Test func `declares the six filter arguments in the schema`() throws {
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try stagedEnvironment())
        let tools = try #require(replies[2])
        let list = try #require(tools.tool("dispatch_list"), "no `list` tool in the listing")
        let schema = try #require(list["inputSchema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])

        for argument in ["id", "state", "backend", "task", "workspace", "tag"] {
            #expect(properties[argument] != nil,
                    "`\(argument)` is a declared filter argument: \(properties.keys.sorted())")
        }
        // Null must be expressible for workspace — it is a value, not an
        // omission — exactly as `dispatch` already declares it.
        let workspace = try #require(properties["workspace"] as? [String: Any],
                                     "workspace is missing from the schema")
        let type = workspace["type"]
        let spellsNull = (type as? [String])?.contains("null") == true
            || ((type as? [Any])?.contains { $0 as? String == "null" } == true)
        #expect(spellsNull,
                "workspace's schema admits explicit null: \(String(describing: type))")
        // Every FILTER stays optional. Asserted by name rather than by an empty
        // `required` list, because `scope` is required now (ADR 034) and an
        // emptiness check would conflate two different claims — that no filter
        // is compulsory, and that nothing at all is.
        let required = schema["required"] as? [String] ?? []
        for argument in ["id", "state", "backend", "task", "workspace", "tag"] {
            #expect(!required.contains(argument),
                    "`\(argument)` is a narrowing a caller chooses, never one it owes: \(required)")
        }
    }

    @Test func `changes nothing when no filter is given`() throws {
        let planted = try plantThreeDistinctRecords()
        let environment = try stagedEnvironment()

        let page = try listedPage(from: environment)

        #expect(page.identifiers == [planted.auth, planted.refactor, planted.parser],
                "the unfiltered traversal is exactly what shipped: \(page.raw)")
        // Round 3, obligation 70: when all filter fields are absent the
        // shipped grammar is unchanged — no progress line, no membership
        // vocabulary, nothing for an existing consumer to trip on.
        #expect(page.advanced == nil && !page.raw.contains("advanced-this-page"),
                "an unfiltered page carries no progress line: \(page.raw)")
        // The same for the three lines a filtered page states about its search:
        // an unfiltered traversal has no filter, so it has nothing to report
        // about one, and an existing consumer meets exactly what shipped.
        #expect(page.matched == nil && page.examined == nil && page.moreRemain == nil,
                "an unfiltered page states no search of its own: \(page.raw)")
        #expect(!page.raw.contains("matched:") && !page.raw.contains("examined:")
            && !page.raw.contains("more-remain:"),
                "and its text is byte-for-byte the shipped grammar: \(page.raw)")
        #expect(!page.raw.contains("filter-membership")
            && !page.raw.contains("filter-unknown-fields"),
                "an unfiltered page carries no filter vocabulary: \(page.raw)")
    }

    @Test func `catalogues current tags before a caller chooses one`() throws {
        _ = try plantThreeDistinctRecords()
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_tags", ["scope": "global"])],
                              environment: try stagedEnvironment())
        let answer = try #require(replies[2])

        #expect(!answer.isError, "the tag catalogue was refused: \(answer.text)")
        #expect(answer.text == """
            tag-display: ⁨Card #296⁩
            workers: 2

            tag-display: ⁨Collision⁩
            workers: 1
            """, "the catalogue reports only exact tags on live workers: \(answer.text)")
    }
}
//: @use-case:end dispatch.enumeration.a_filter_narrows_the_listing_to_what_matches
