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

    /// The raw bounds, spelled here rather than read from the build. A bound a
    /// test takes from the code under test is not a bound.
    private static let taskFilterBytes = 2048
    private static let workspaceFilterBytes = 1024
    /// The bound the needle is held to AFTER the canonical caseless transform.
    private static let foldedTaskFilterBytes = taskFilterBytes * 3

    @Test func `a task filter of exactly the raw bound is answered rather than refused`() throws {
        // The bound is a CEILING, not a barrier: 2048 bytes is the last needle
        // a caller may spell. The oversized loop above asks for a megabyte —
        // five hundred times past it — so a build that refused ON the bound
        // (`<` where `<=` is written) passes that loop and loses the longest
        // needle anybody is allowed to type, as a refusal rather than as an
        // empty page.
        let needle = String(repeating: "n", count: Self.taskFilterBytes)
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "FILTER JOURNEY: \(needle) and more"), under: records)
        // A neighbour that does not carry it, so the filter provably narrowed
        // rather than the root happening to hold one record.
        try plantRecord(in: "succeeded", at: 2)

        let page = try filteredListedPage(from: try stagedEnvironment(), filter: ["task": needle])

        #expect(!page.isError,
                """
                    a \(needle.utf8.count)-byte needle is exactly the bound and was refused, \
                    so the longest needle a caller may spell is one nobody may spell: \
                    \(page.raw.prefix(200))
                    """)
        #expect(page.identifiers == [plantedIdentifier(1)],
                """
                    the needle on the bound was accepted and then matched nothing, which is \
                    the empty answer a refusal was at least honest about: \(page.raw.prefix(200))
                    """)
    }

    @Test func `a task filter one byte past the raw bound is refused`() throws {
        // The other side of the same byte. Without it the bound could sit
        // anywhere above 2048 and the test above would not notice.
        try plantRecord(in: "succeeded", at: 1)
        let needle = String(repeating: "n", count: Self.taskFilterBytes + 1)

        let page = try filteredListedPage(from: try stagedEnvironment(), filter: ["task": needle])

        #expect(page.isError,
                "a \(needle.utf8.count)-byte needle passed the raw bound: \(page.raw.prefix(200))")
        #expect(page.raw.hasPrefix("refused"),
                "an oversized input is a refusal, never a fault: \(page.raw.prefix(200))")
        #expect(!page.raw.contains(strayKeyRefusal),
                "the refusal is about the SIZE, not the key: \(page.raw.prefix(200))")
        #expect(page.rows.isEmpty, "a refusal returns no rows: \(page.raw.prefix(200))")
    }

    /// The scalar that expands the most under the matching profile, in BYTES:
    /// U+0390 is two bytes and its canonical decomposition is U+03B9 U+0308
    /// U+0301, six. None of the three has a case fold, so the decomposition is
    /// already the canonical caseless form — which is why this test can name the
    /// transformed size without reproducing the build's fold table.
    private static let threefoldScalar = "\u{0390}"

    @Test func `a needle that folds to exactly the folded bound is still answered`() throws {
        // The bound after folding, which no fixture reaches: the oversized loop
        // above is refused on RAW size long before anything is transformed, so
        // the folded bound has never been exercised at all.
        //
        // 1024 of these is 2048 raw bytes — on the raw bound — and 6144 folded,
        // exactly the folded bound. A build that refused ON it (`<` where `<=`
        // is written) answers a needle it can perfectly well match with
        // "the task filter folds to 6144 bytes, over the 6144-byte bound".
        let needle = String(repeating: Self.threefoldScalar, count: Self.taskFilterBytes / 2)
        #expect(needle.utf8.count == Self.taskFilterBytes,
                "the fixture is not one: \(needle.utf8.count) raw bytes")
        #expect(needle.decomposedStringWithCanonicalMapping.utf8.count
            == Self.foldedTaskFilterBytes,
                """
                    the fixture is not one: it decomposes to \
                    \(needle.decomposedStringWithCanonicalMapping.utf8.count) bytes rather than \
                    landing on the folded bound
                    """)

        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "FILTER JOURNEY: \(needle) and more"), under: records)
        try plantRecord(in: "succeeded", at: 2)

        let page = try filteredListedPage(from: try stagedEnvironment(), filter: ["task": needle])

        #expect(!page.isError,
                "a needle folding to exactly the bound was refused: \(page.raw.prefix(200))")
        #expect(page.identifiers == [plantedIdentifier(1)],
                """
                    the needle was accepted and matched nothing, so the record carrying it \
                    is unfindable by the text it contains: \(page.raw.prefix(200))
                    """)
    }

    @Test func `a workspace filter of exactly the raw bound is answered rather than refused`()
        throws
    {
        // `PATH_MAX` is 1024 including the terminator, so a path this long is
        // the longest a record can carry — and the oversized loop above asks
        // with five kilobytes, which is nothing like this byte.
        let path = "/" + String(repeating: "w", count: Self.workspaceFilterBytes - 1)
        try plant(PlantedRecord(id: plantedIdentifier(1), workspacePath: path), under: records)
        // A neighbour with no workspace at all, so the filter provably narrowed.
        try plantRecord(in: "succeeded", at: 2)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["workspace": path])

        #expect(!page.isError,
                """
                    a \(path.utf8.count)-byte path is exactly the bound and was refused, so a \
                    dispatch in the longest workspace a filesystem allows cannot be asked \
                    for by its own path: \(page.raw.prefix(200))
                    """)
        #expect(page.identifiers == [plantedIdentifier(1)],
                """
                    the path on the bound was accepted and then matched the record carrying \
                    that exact path not at all: \(page.raw.prefix(200))
                    """)
    }

    @Test func `a workspace filter one byte past the raw bound is refused`() throws {
        try plantRecord(in: "succeeded", at: 1)
        let path = "/" + String(repeating: "w", count: Self.workspaceFilterBytes)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["workspace": path])

        #expect(page.isError,
                "a \(path.utf8.count)-byte path passed the raw bound: \(page.raw.prefix(200))")
        #expect(page.raw.hasPrefix("refused"),
                "an oversized input is a refusal, never a fault: \(page.raw.prefix(200))")
        #expect(!page.raw.contains(strayKeyRefusal),
                "the refusal is about the SIZE, not the key: \(page.raw.prefix(200))")
        #expect(page.rows.isEmpty, "a refusal returns no rows: \(page.raw.prefix(200))")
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
