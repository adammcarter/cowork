//: @use-case:dispatch.enumeration.exact_filters_compare_exact_bytes
import Foundation
import Testing

/// The journey for `dispatch.enumeration.exact_filters_compare_exact_bytes`.
///
/// Only the TASK predicate is transformed. `id`, `state`, `backend` and
/// `workspace` are EXACT — and exact means the persisted value's bytes, not
/// Swift's canonical-equivalence `String ==`, not case folding, and never
/// filesystem identity. The v3 design records why as a bug its author wrote:
/// folding `backend: "Claude"` and `backend: "claude"` together would let a
/// cursor minted under one resume under the other and silently skip valid
/// earlier matches.
@Suite
struct ExactFiltersCompareExactBytesJourney {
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

    @Test func `keeps backend case variants distinct`() throws {
        let capitalised = plantedIdentifier(1)
        try plant(PlantedRecord(id: capitalised, backend: "Claude",
                                task: "FILTER JOURNEY: sent to Claude"), under: records)
        let lowered = plantedIdentifier(2)
        try plant(PlantedRecord(id: lowered, backend: "claude",
                                task: "FILTER JOURNEY: sent to claude"), under: records)
        let environment = try stagedEnvironment()

        let upper = try filteredListedPage(from: environment, filter: ["backend": "Claude"])
        #expect(upper.identifiers == [capitalised],
                "backend is exact — Claude is not claude: \(upper.raw)")

        let lower = try filteredListedPage(from: environment, filter: ["backend": "claude"])
        #expect(lower.identifiers == [lowered],
                "and claude is not Claude: \(lower.raw)")
    }

    @Test func `keeps composed and decomposed exact values distinct`() throws {
        // The same visible word in two Unicode spellings: U+00E9 against
        // e + U+0301. Swift's `==` calls them equal; the exact comparator
        // must not, or two cursors' fingerprints collide across genuinely
        // different byte sequences.
        let composed = plantedIdentifier(1)
        try plant(PlantedRecord(id: composed, backend: "caf\u{E9}",
                                task: "FILTER JOURNEY: composed backend",
                                workspacePath: "/tmp/caf\u{E9}"), under: records)
        let decomposed = plantedIdentifier(2)
        try plant(PlantedRecord(id: decomposed, backend: "cafe\u{301}",
                                task: "FILTER JOURNEY: decomposed backend",
                                workspacePath: "/tmp/cafe\u{301}"), under: records)
        let environment = try stagedEnvironment()

        let backendPage = try filteredListedPage(from: environment,
                                                 filter: ["backend": "caf\u{E9}"])
        #expect(backendPage.identifiers == [composed],
                """
                    canonical equivalence is not byte equality — a backend filter that \
                    matched both spellings quietly normalised the caller's bytes: \
                    \(backendPage.raw)
                    """)

        let workspacePage = try filteredListedPage(from: environment,
                                                   filter: ["workspace": "/tmp/cafe\u{301}"])
        #expect(workspacePage.identifiers == [decomposed],
                "the workspace comparator obeys the same rule: \(workspacePage.raw)")
    }

    @Test func `compares workspace paths lexically not by filesystem identity`() throws {
        let dotted = plantedIdentifier(1)
        try plant(PlantedRecord(id: dotted,
                                task: "FILTER JOURNEY: dotted path spelling",
                                workspacePath: "/tmp/filter-exact/./app"), under: records)
        let plain = plantedIdentifier(2)
        try plant(PlantedRecord(id: plain,
                                task: "FILTER JOURNEY: plain path spelling",
                                workspacePath: "/tmp/filter-exact/app"), under: records)
        let environment = try stagedEnvironment()

        // The two spellings name the same directory on any filesystem; the
        // filter compares the PERSISTED bytes and resolves nothing.
        let plainAsk = try filteredListedPage(from: environment,
                                              filter: ["workspace": "/tmp/filter-exact/app"])
        #expect(plainAsk.identifiers == [plain],
                "a `.` segment is a different spelling, not the same path: \(plainAsk.raw)")

        let dottedAsk = try filteredListedPage(from: environment,
                                               filter: ["workspace": "/tmp/filter-exact/./app"])
        #expect(dottedAsk.identifiers == [dotted],
                "and the dotted spelling finds only its own record: \(dottedAsk.raw)")

        // A trailing slash is one byte more.
        let trailing = try filteredListedPage(from: environment,
                                              filter: ["workspace": "/tmp/filter-exact/app/"])
        #expect(trailing.rows.isEmpty,
                "a trailing slash is a different byte sequence: \(trailing.raw)")

        // A symlink to the recorded directory is a different byte sequence
        // too — filtering must not consult the filesystem to decide a match.
        let real = URL(fileURLWithPath: stage.path("real-workspace"))
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let alias = URL(fileURLWithPath: stage.path("alias-workspace"))
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let linked = plantedIdentifier(3)
        try plant(PlantedRecord(id: linked,
                                task: "FILTER JOURNEY: recorded under the real path",
                                workspacePath: real.path), under: records)

        let viaAlias = try filteredListedPage(from: environment,
                                              filter: ["workspace": alias.path])
        #expect(viaAlias.rows.isEmpty,
                """
                    the alias reaches the same directory and is not the persisted \
                    spelling — a filter that resolved it did filesystem work the \
                    contract forbids: \(viaAlias.raw)
                    """)
        let viaReal = try filteredListedPage(from: environment,
                                             filter: ["workspace": real.path])
        #expect(viaReal.identifiers == [linked],
                "the persisted spelling is the one that matches: \(viaReal.raw)")
    }

    @Test func `matches an id by its exact bytes`() throws {
        // Planted lowercase, as every fixture here is; cowork's own minting is
        // uppercase, and BOTH are valid identifiers in one root. Exact means
        // the uppercase spelling of the same UUID is a different question.
        let lower = plantedIdentifier(body: "0000000a")
        try plant(PlantedRecord(id: lower, task: "FILTER JOURNEY: a lowercase identifier"),
                  under: records)
        let environment = try stagedEnvironment()

        let asPlanted = try filteredListedPage(from: environment, filter: ["id": lower])
        #expect(asPlanted.identifiers == [lower],
                "the record's own spelling matches: \(asPlanted.raw)")

        let uppercased = try filteredListedPage(from: environment,
                                                filter: ["id": lower.uppercased()
                                                    .replacingOccurrences(of: "D_", with: "d_")])
        #expect(!uppercased.isError,
                "an uppercase UUID body is valid identifier syntax: \(uppercased.raw)")
        #expect(uppercased.rows.isEmpty,
                """
                    and it is a different byte sequence, so it matches nothing — id is \
                    exact, not case-blind: \(uppercased.raw)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.exact_filters_compare_exact_bytes
