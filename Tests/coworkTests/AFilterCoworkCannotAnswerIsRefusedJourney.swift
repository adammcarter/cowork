//: @use-case:dispatch.enumeration.a_filter_cowork_cannot_answer_is_refused
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_filter_cowork_cannot_answer_is_refused`.
///
/// ADR 016 clause 4 forbids answering a malformed question with a well-formed
/// empty answer. `state` is a CLOSED vocabulary, so `runing` is a question
/// cowork cannot answer and is refused before any scan; `backend` is an OPEN
/// one, refused only by its own syntax and byte bound — never by membership in
/// today's configuration, because `list` covers the whole root and a retired
/// backend's work is ordinary history. An empty task filter is refused because
/// `contains("")` would silently mean "no filter". Every string filter is
/// bounded in raw bytes before any transformation spends work on it.
///
/// The refusal under test is a VALUE refusal. The shipped build refuses these
/// calls too — as undeclared arguments — and that spelling is asserted absent,
/// because "state is not an argument" and "runing is not a state" are
/// different contracts and only the second is this slice.
@Suite
struct AFilterCoworkCannotAnswerIsRefusedJourney {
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

    /// The shipped stray-key refusal, which every filtered call currently
    /// receives. A refusal test that matched it would be green against the
    /// wrong contract.
    private let strayKeyRefusal = "is not an argument it declares"

    /// The states nothing has ended yet; their records carry no verdict.
    private static let live = ["queued", "launching", "running"]
    private static let declaredEndings = ["needs_input", "blocked"]

    private func plantRecord(in state: String, at rank: Int) throws {
        if Self.live.contains(state) {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: recorded \(state)",
                                    state: state, verdictState: nil, verdictStrength: nil,
                                    containment: "pending", settlement: "pending"),
                      under: records)
        } else {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: recorded \(state)",
                                    state: state, verdictState: state,
                                    verdictStrength: Self.declaredEndings.contains(state)
                                        ? "declared" : "exit_code_only"),
                      under: records)
        }
    }

    @Test(arguments: ["queued", "launching", "running", "succeeded", "failed", "cancelled",
                      "timed_out", "needs_input", "blocked"])
    func `accepts every state in the closed vocabulary`(state: String) throws {
        try plantRecord(in: state, at: 1)
        // A neighbour in another state, so the filter provably narrowed.
        try plantRecord(in: state == "succeeded" ? "failed" : "succeeded", at: 2)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["state": state])

        #expect(!page.isError, "`\(state)` is inside the vocabulary and was refused: \(page.raw)")
        #expect(page.identifiers == [plantedIdentifier(1)],
                "`\(state)` matched exactly its own record: \(page.raw)")
    }

    @Test(arguments: ["runing", "RUNNING", " running", "Succeeded", "done", ""])
    func `refuses a state outside the closed vocabulary before any scan`(spelling: String) throws {
        try plantRecord(in: "running", at: 1)
        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["state": spelling])

        #expect(page.isError,
                """
                    `\(spelling)` is not a lifecycle state, and an empty page here would \
                    conceal the typo — ADR 016 clause 4: \(page.raw)
                    """)
        #expect(page.raw.hasPrefix("refused"),
                "a bad value is a refusal, never a fault: \(page.raw)")
        #expect(!page.raw.contains(strayKeyRefusal),
                """
                    `state` is a DECLARED argument whose value is outside the closed \
                    vocabulary; the stray-key refusal is the wrong contract: \(page.raw)
                    """)
        #expect(page.rows.isEmpty, "a refusal returns no rows: \(page.raw)")
    }

    @Test func `refuses an empty task filter rather than honouring it`() throws {
        try plantRecord(in: "succeeded", at: 1)
        let page = try filteredListedPage(from: try stagedEnvironment(), filter: ["task": ""])

        #expect(page.isError,
                """
                    contains("") matches everything, so an empty needle would silently \
                    mean "no filter" — the degradation ADR 016 clause 4 forbids, wearing \
                    the costume of a successful call: \(page.raw)
                    """)
        #expect(!page.raw.contains(strayKeyRefusal),
                "the refusal is about the empty VALUE, not about the key: \(page.raw)")
        #expect(page.rows.isEmpty, "an empty needle never matched anything: \(page.raw)")
    }

    @Test func `never lets an ignorable needle unfilter the listing`() throws {
        // A zero-width space is a real scalar the records below do not
        // contain. Whatever the canonical-caseless profile does with it —
        // refuse it as transformation-empty, or evaluate it honestly — the one
        // forbidden answer is the unfiltered listing.
        try plantRecord(in: "succeeded", at: 1)
        try plantRecord(in: "failed", at: 2)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["task": "\u{200B}"])

        #expect(!page.raw.contains(strayKeyRefusal),
                "`task` is a declared argument: \(page.raw)")
        #expect(page.rows.isEmpty,
                """
                    records containing no zero-width space came back for a needle that is \
                    one — the needle degenerated to contains(""): \(page.raw)
                    """)
    }

    @Test func `bounds every string filter in raw bytes before any work`() throws {
        try plantRecord(in: "succeeded", at: 1)
        let environment = try stagedEnvironment()
        let oversized: [(field: String, value: String)] = [
            ("task", String(repeating: "a", count: 1_048_576)),
            ("backend", String(repeating: "b", count: 5000)),
            ("workspace", "/" + String(repeating: "p", count: 5000)),
        ]

        for filter in oversized {
            let page = try filteredListedPage(from: environment,
                                              filter: [filter.field: filter.value])
            #expect(page.isError,
                    """
                        a \(filter.value.utf8.count)-byte \(filter.field) filter passed the \
                        raw input bound — the request itself became the resource attack: \
                        \(page.raw.prefix(200))
                        """)
            #expect(page.raw.hasPrefix("refused"),
                    "an oversized input is a refusal, never a fault: \(page.raw.prefix(200))")
            #expect(!page.raw.contains(strayKeyRefusal),
                    "the refusal is about the SIZE, not the key: \(page.raw.prefix(200))")
        }
    }

    @Test func `refuses a backend by syntax and never by configuration membership`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                backend: "some_other_backend",
                                task: "FILTER JOURNEY: someone else's history"),
                  under: records)
        let environment = try stagedEnvironment()

        // Valid syntax, absent from today's config, matching no record either:
        // the owner's honest empty answer, never a refusal — refusing would
        // make retired backends' work permanently unfindable.
        let unconfigured = try filteredListedPage(from: environment,
                                                  filter: ["backend": "ghost_backend"])
        #expect(!unconfigured.isError,
                """
                    a backend absent from today's snapshot is ordinary history, not a \
                    malformed question — enumerable is not closed: \(unconfigured.raw)
                    """)
        #expect(unconfigured.rows.isEmpty && unconfigured.cursor == nil,
                "no record carries it, so the honest empty page: \(unconfigured.raw)")

        // An empty backend is refused by the identifier's own syntax.
        let empty = try filteredListedPage(from: environment, filter: ["backend": ""])
        #expect(empty.isError && !empty.raw.contains(strayKeyRefusal),
                "an empty backend name is not a backend: \(empty.raw)")
    }

    @Test func `validates id syntax and answers a valid absent id honestly`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "FILTER JOURNEY: the one real dispatch"),
                  under: records)
        let environment = try stagedEnvironment()

        // Shapes that are not identifiers cowork could ever have minted: a
        // partial id, an uppercased prefix, one byte over, a fullwidth-digit
        // lookalike, and not an id at all.
        let malformed = ["d_A1B2",
                         "D_00000001-0000-4000-8000-000000000000",
                         "d_00000001-0000-4000-8000-0000000000000",
                         "d_ffffffff-0000-4000-8000-00000000000\u{FF10}",
                         "not-an-id"]
        for spelling in malformed {
            let page = try filteredListedPage(from: environment, filter: ["id": spelling])
            #expect(page.isError,
                    """
                        \(spelling.debugDescription) is not a dispatch identifier and an \
                        empty page would conceal that: \(page.raw)
                        """)
            #expect(!page.raw.contains(strayKeyRefusal),
                    "the refusal is about the malformed VALUE: \(page.raw)")
        }

        // Valid shape, nothing behind it: the honest empty traversal.
        let absent = try filteredListedPage(
            from: environment, filter: ["id": "d_ffffffff-0000-4000-8000-000000000000"])
        #expect(!absent.isError, "a valid unknown id is a fair question: \(absent.raw)")
        #expect(absent.rows.isEmpty && absent.cursor == nil,
                "and its answer is the empty page an empty store gives: \(absent.raw)")
    }
}
//: @use-case:end dispatch.enumeration.a_filter_cowork_cannot_answer_is_refused
