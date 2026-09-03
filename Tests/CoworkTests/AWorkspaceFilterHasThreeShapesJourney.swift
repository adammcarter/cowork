//: @use-case:dispatch.enumeration.a_workspace_filter_distinguishes_absent_null_and_path
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_workspace_filter_distinguishes_absent_null_and_path`.
///
/// The workspace filter has THREE shapes, and collapsing any two is the bug
/// the design names by line number: an omitted key restricts nothing; explicit
/// `null` means only records whose workspace is ESTABLISHED absent; a string
/// is an exact path. The discrimination already exists in this codebase and is
/// proven — `main.swift` matches `.null?` for present-and-null and falls
/// through for absent, refusing rather than reading absence as the widest
/// grant — and the filter must use that same shape.
///
/// The words `none applied` are the renderer's own for an established-absent
/// workspace, and a PATH spelt with those bytes must never be read as the
/// sentinel: the fourth fixture below is a record whose workspacePath is the
/// literal string.
@Suite
struct AWorkspaceFilterHasThreeShapesJourney {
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

    /// One record with no workspace at all, one with a real path, and one
    /// whose PATH is the literal words the renderer uses for absence.
    private func plantTheThreeShapes() throws -> (none: String, pathed: String,
                                                  literal: String) {
        let none = plantedIdentifier(1)
        try plant(PlantedRecord(id: none,
                                task: "FILTER JOURNEY: ran nowhere in particular"),
                  under: records)
        let pathed = plantedIdentifier(2)
        try plant(PlantedRecord(id: pathed,
                                task: "FILTER JOURNEY: ran in a directory",
                                workspacePath: "/tmp/filter-journey/app"),
                  under: records)
        let literal = plantedIdentifier(3)
        try plant(PlantedRecord(id: literal,
                                task: "FILTER JOURNEY: ran in a perverse directory",
                                workspacePath: "none applied"),
                  under: records)
        return (none, pathed, literal)
    }

    @Test func `matches only an established absent workspace on null`() throws {
        let planted = try plantTheThreeShapes()

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["workspace": NSNull()])

        #expect(!page.isError, "explicit null is a value the filter declares: \(page.raw)")
        #expect(page.identifiers == [planted.none],
                """
                    null means "no directory action was applied", established from the \
                    record — not a path, and not the literal words: \(page.raw)
                    """)
    }

    @Test func `restricts nothing when the workspace key is omitted`() throws {
        let planted = try plantTheThreeShapes()

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["task": "FILTER JOURNEY"])

        #expect(page.identifiers == [planted.none, planted.pathed, planted.literal],
                """
                    an omitted workspace key is no restriction at all — absence is not \
                    null, and null is not absence: \(page.raw)
                    """)
    }

    @Test func `treats a literal none applied path as a path`() throws {
        let planted = try plantTheThreeShapes()

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["workspace": "none applied"])

        #expect(!page.isError, "a perverse path is still a path: \(page.raw)")
        #expect(page.identifiers == [planted.literal],
                """
                    the string `none applied` is an exact path comparison and never a \
                    null sentinel — the record that ran nowhere must NOT match: \(page.raw)
                    """)
    }

    @Test func `answers null with unknown for a workspace nobody established`() throws {
        let planted = try plantTheThreeShapes()
        // A record whose workspace CANNOT be read is not a record with no
        // workspace. Treating unavailable as absent would resolve, on no
        // evidence, exactly the question the caller asked.
        let damaged = plantedIdentifier(4)
        try plantUndecodable(damaged, under: records, errorBytes: 64)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["workspace": NSNull()])

        #expect(page.identifiers == [planted.none, damaged],
                """
                    the established-absent record is an ordinary match and the damaged \
                    candidate is included rather than decided: \(page.raw)
                    """)
        let unknown = try #require(page.row(damaged), "the damaged candidate vanished: \(page.raw)")
        #expect(unknown["filter-membership"] == "unknown",
                "cowork never established the workspace, and the row says so: \(page.raw)")
        #expect(unknown["filter-unknown-fields"] == "workspace",
                "the one requested predicate it could not answer: \(page.raw)")
        let established = try #require(page.row(planted.none))
        #expect(established["filter-membership"] == nil,
                "the genuinely workspace-less record is a confirmed match: \(page.raw)")
    }

    @Test func `conjoins null with other predicates three-valuedly`() throws {
        let planted = try plantTheThreeShapes()
        let damaged = plantedIdentifier(4)
        try plantUndecodable(damaged, under: records, errorBytes: 64)
        let environment = try stagedEnvironment()

        // null AND a state the workspace-less record is in: only it, confirmed.
        let narrowed = try filteredListedPage(
            from: environment,
            filter: ["workspace": NSNull(), "state": "succeeded", "task": "nowhere"])
        #expect(narrowed.row(planted.none) != nil,
                "the record satisfying every predicate is returned: \(narrowed.raw)")
        #expect(narrowed.row(planted.pathed) == nil && narrowed.row(planted.literal) == nil,
                "a known-false workspace predicate excludes: \(narrowed.raw)")

        // The damaged candidate has state, task AND workspace all
        // unestablished: no predicate is false, so it is included as unknown,
        // and the unknown set names every requested predicate in the frozen
        // canonical field order — id, state, backend, task, workspace.
        let unknown = try #require(narrowed.row(damaged),
                                   "no false predicate, so the candidate is included: \(narrowed.raw)")
        #expect(unknown["filter-membership"] == "unknown", "\(narrowed.raw)")
        #expect(unknown["filter-unknown-fields"] == "state,task,workspace",
                """
                    every requested-and-unanswerable predicate, once each, in canonical \
                    field order: \(narrowed.raw)
                    """)

        // null AND a task no record has: the empty page, with the damaged
        // candidate still included as unknown — its task might be the match.
        let contradiction = try filteredListedPage(
            from: environment,
            filter: ["workspace": NSNull(), "task": "no record says this"])
        #expect(contradiction.identifiers == [damaged],
                """
                    established records are excluded by their false task predicate; the \
                    damaged candidate alone remains, as unknown: \(contradiction.raw)
                    """)
    }
//: @use-case:end dispatch.enumeration.a_workspace_filter_distinguishes_absent_null_and_path

//: @use-case:dispatch.workspace.list_refuses_provisioned_as_a_stored_path_filter
    @Test func `refuses provisioned because list filters stored paths`() throws {
        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["workspace": "provisioned"])

        #expect(page.isError)
        #expect(page.raw == """
            refused: dispatch_list filters recorded absolute workspace paths; provisioned is a dispatch \
            selection, not a stored path
            """)
        #expect(page.rows.isEmpty, "a refusal never returns a plausible empty match set")
    }
//: @use-case:end dispatch.workspace.list_refuses_provisioned_as_a_stored_path_filter
}
