//: @use-case:dispatch.enumeration.no_row_can_be_hidden_by_its_own_size
import Foundation
import Testing

/// The journey for `dispatch.enumeration.no_row_can_be_hidden_by_its_own_size`.
///
/// This is the row four design versions died on. A page budget in front of an
/// unbounded row is not a budget: put a task larger than a whole page before
/// that page and every available move breaks a promise — return it and the
/// budget is a lie, skip it and advance and a dispatch is hidden, skip it
/// without advancing and the cursor stalls, fault the page and everything after
/// it is unreachable. There is no fifth move, so the ROW is bounded instead and
/// the page budget is required to be at least one maximum row.
///
/// Round 5 then showed that bounding the task alone proves nothing, because a
/// damaged row carrying a raw decoder description recreates the same dead end.
/// So a record whose stored state is a two-megabyte invalid value is planted
/// here on purpose: a reader that hands `localizedDescription` to the row makes
/// a two-megabyte page out of it.
///
/// The fixtures are PLANTED rather than dispatched, and that is a deliberate
/// limit rather than a shortcut. A two-megabyte task cannot be delivered in
/// `argv`, a backend name this long will not load from configuration, and no
/// worker produces a decoder fault on demand. What is under test here is what a
/// READER does with what is on disk, and the store is a documented read surface.
@Suite
struct NoRowCanBeHiddenByItsSizeJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// Larger than any page budget a build could defensibly choose, and larger
    /// than the whole of the measured retention for a record by three orders of
    /// magnitude.
    private static let oversizedTaskBytes = 2 * 1024 * 1024

    /// What one page may never exceed, whatever is behind it.
    ///
    /// Generous on purpose. It is not a claim about the real budget — the point
    /// is that nine rows over eight megabytes of records must be measured in
    /// kilobytes, and any implementation that carries a payload through into
    /// the page blows this by orders of magnitude rather than by a little.
    private static let pageCeiling = 64 * 1024

    /// Nine records, in lexical positions 1 to 9.
    ///
    /// The oversized tasks sit FIRST, in the MIDDLE and LAST because position in
    /// the order is the whole question: a row that cannot be returned takes out
    /// the start of the traversal, its middle, or its tail, and those fail
    /// differently.
    private func plantTheAwkwardOnes() throws {
        let enormous = String(repeating: "L", count: Self.oversizedTaskBytes)
        for rank in [1, 5, 9] {
            try plant(PlantedRecord(id: plantedIdentifier(rank), task: enormous), under: records)
        }
        for rank in [2, 4, 8] {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "LIST JOURNEY: an ordinary planted record"),
                      under: records)
        }
        // A configured name longer than the bound is refused at config load, so
        // the only way one reaches a reader is a record already on disk — which
        // is exactly the case the row has to survive.
        try plant(PlantedRecord(id: plantedIdentifier(3),
                                backend: String(repeating: "b", count: 4096)), under: records)
        // A path at the platform limit. `PATH_MAX` is 1024 including the
        // terminator, so this is as long as a real one can be.
        try plant(PlantedRecord(id: plantedIdentifier(7),
                                workspacePath: "/" + String(repeating: "w", count: 1022)),
                  under: records)
        try plantUndecodable(plantedIdentifier(6), under: records,
                             errorBytes: Self.oversizedTaskBytes)
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
    }

    private var everyPlantedIdentifier: [String] { (1...9).map(plantedIdentifier) }

    @Test func `an oversized row is returned wherever it falls in the order`() throws {
        try plantTheAwkwardOnes()
        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)
        let returned = everyListedIdentifier(pages)

        #expect(returned.sorted() == everyPlantedIdentifier,
                "a row was hidden, or one was returned twice: \(returned)")

        let page = ListedPage(text: pages.map(\.raw).joined(separator: "\n"), isError: false)
        for rank in [1, 5, 9] {
            let row = try #require(page.row(plantedIdentifier(rank)),
                                   "the oversized row at position \(rank) never came back")
            #expect(row["task-truncated"] == "true",
                    "a preview standing in for two megabytes must say it is standing in")
            #expect(row["task-bytes"] == "\(Self.oversizedTaskBytes)",
                    "and the true length is said plainly rather than left to be guessed")
        }
    }

    @Test func `the cursor advances past every row it returned`() throws {
        try plantTheAwkwardOnes()
        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)
        let returned = everyListedIdentifier(pages)

        #expect(pages.count > 1, "two rows a page over nine records is more than one page")
        #expect(pages.last?.cursor == nil,
                "a traversal that never drops its cursor is one that never ends")
        #expect(Set(returned).count == returned.count,
                "a page rescanned ground an earlier page had already covered: \(returned)")
        for page in pages where page.cursor != nil {
            #expect(!page.rows.isEmpty,
                    """
                        a page returned nothing and still asked to be continued, which is \
                        the stall an oversized row was always going to cause: \(page.raw)
                        """)
        }
    }

    @Test func `a damaged record's fault cannot become the page`() throws {
        try plantTheAwkwardOnes()
        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)
        let page = ListedPage(text: pages.map(\.raw).joined(separator: "\n"), isError: false)

        let damaged = try #require(page.row(plantedIdentifier(6)),
                                   "the damaged record vanished instead of being tagged")
        #expect(damaged["error"] == "undecodable",
                "a fixed code a caller can branch on, not a sentence it has to read")
        #expect(damaged["detail"]?.contains(String(repeating: "X", count: 1024)) != true,
                "the offending bytes were carried into the row: \(damaged["detail"]?.prefix(200) ?? "")")
        #expect(page.row(plantedIdentifier(7)) != nil,
                "and a damaged record did not take the rest of the traversal down with it")
    }

    @Test func `a page stays small however large the records behind it are`() throws {
        try plantTheAwkwardOnes()
        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)

        for page in pages {
            #expect(page.raw.utf8.count <= Self.pageCeiling,
                    "a page of at most two rows came back as \(page.raw.utf8.count) bytes")
        }
        let page = ListedPage(text: pages.map(\.raw).joined(separator: "\n"), isError: false)
        #expect(page.row(plantedIdentifier(3)) != nil,
                "the row with a four-kilobyte backend name is still returned")
        #expect(page.row(plantedIdentifier(7))?["workspace-truncated"] != nil,
                "and a path at the platform limit says whether it is the whole of it")
    }
}
//: @use-case:end dispatch.enumeration.no_row_can_be_hidden_by_its_own_size
