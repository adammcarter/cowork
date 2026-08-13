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
    /// is that ten rows over eight megabytes of records must be measured in
    /// kilobytes, and any implementation that carries a payload through into
    /// the page blows this by orders of magnitude rather than by a little.
    private static let pageCeiling = 64 * 1024

    /// What one PREVIEW may never exceed.
    ///
    /// Generous for the same reason, and already implied by the suite next
    /// door: two tasks sharing four kilobytes of opening are both marked
    /// truncated there, so the real bound is below that and this is an outer
    /// wall rather than the bound itself. It is here because the bound had no
    /// direct assertion anywhere — every existing check reads the preview by
    /// substring, and a row echoing a whole four-kilobyte task passes every one
    /// of them.
    private static let previewCeiling = 4 * 1024

    /// What the detail on a damaged row may never exceed.
    ///
    /// A fixed error code PLUS a bounded detail: the detail has to BE there, or
    /// a caller is told a record is undecodable and nothing about which one or
    /// why, and it has to be bounded, or the dead end round 4 closed reopens
    /// through the error path.
    private static let detailCeiling = 1024

    /// Larger than any pre-decode limit a build could defensibly choose.
    ///
    /// The limit defends against a pathological file and never against a large
    /// but legitimate task — a real record is measured in kilobytes, and the
    /// two-megabyte tasks above are still ordinary rows. Sixty-four megabytes
    /// is not a record anything wrote.
    private static let pathologicalRecordBytes = 64 * 1024 * 1024

    /// Ten records, in lexical positions 1 to 10.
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
                                workspacePath: Self.pathAtThePlatformLimit),
                  under: records)
        try plantUndecodable(plantedIdentifier(6), under: records,
                             errorBytes: Self.oversizedTaskBytes)
        // Past the platform limit, which only a record can carry: no real
        // workspace resolves to this, and that is what makes it the one path a
        // row MUST report as cut. At the limit above, whether the bound was
        // reached is the build's business; here there is no bound it could have
        // chosen that fits.
        try plant(PlantedRecord(id: plantedIdentifier(10),
                                workspacePath: Self.pathPastAnyBound),
                  under: records)
    }

    /// As long as a real path can be — `PATH_MAX` is 1024 including the
    /// terminator.
    private static let pathAtThePlatformLimit = "/" + String(repeating: "w", count: 1022)

    /// Four kilobytes, which no filesystem here would have produced and no row
    /// bound can defensibly carry whole.
    private static let pathPastAnyBound = "/" + String(repeating: "p", count: 4095)

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
    }

    private var everyPlantedIdentifier: [String] { (1...10).map(plantedIdentifier) }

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
            let preview = row.display("task") ?? ""
            #expect(!preview.isEmpty,
                    "a preview of nothing is a row nobody can recognise their work in")
            #expect(preview.utf8.count <= Self.previewCeiling,
                    """
                        the preview is the bound the whole design rests on, and it came back \
                        \(preview.utf8.count) bytes
                        """)
            #expect(String(repeating: "L", count: Self.oversizedTaskBytes).hasPrefix(preview),
                    "and it is the opening of the task rather than something made up about it")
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
        // Required rather than read through an optional: `detail == nil` made
        // the old check pass, and a row carrying a code and NOTHING else is not
        // the "fixed code plus a bounded detail" the design owes — it tells a
        // caller a record is damaged and nothing about which damage.
        let detail = try #require(damaged["detail"],
                                  "a tagged row with no detail at all: \(damaged.fields)")
        #expect(!detail.isEmpty)
        #expect(detail.utf8.count <= Self.detailCeiling,
                "the detail is bounded too, or the dead end reopens through the error path")
        #expect(!detail.contains(String(repeating: "X", count: 1024)),
                "the offending bytes were carried into the row: \(detail.prefix(200))")
        #expect(page.row(plantedIdentifier(7)) != nil,
                "and a damaged record did not take the rest of the traversal down with it")
    }

    @Test func `a record nothing may open is tagged unreadable rather than undecodable`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "LIST JOURNEY: readable"),
                  under: records)
        try plantUnreadable(plantedIdentifier(2), under: records)
        let closed = recordFile(of: plantedIdentifier(2), under: records).path
        #expect(!FileManager.default.isReadableFile(atPath: closed),
                """
                    the fixture is not one: this account can still read a record it closed to \
                    everybody, so there is nothing here to be refused by
                    """)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(2)),
                               "a record cowork could not open simply vanished: \(page.raw)")

        #expect(row["error"] == "unreadable",
                """
                    cowork could not OPEN this one, which a person fixes with a permission — \
                    calling it undecodable sends them looking for damage that is not there
                    """)
        let detail = try #require(row["detail"], "a tagged row with no detail: \(row.fields)")
        #expect(detail.utf8.count <= Self.detailCeiling)
        #expect(page.row(plantedIdentifier(1))?["state"] == "succeeded",
                "and the readable record beside it is untouched")
    }

    @Test func `a record too large to project is unreadable rather than silently skipped`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "LIST JOURNEY: an ordinary record"),
                  under: records)
        // Valid JSON from end to end. The limit in front of it is a defence
        // against a pathological file, so what it produces is "too large to
        // project" — never `undecodable`, which would describe damage that is
        // not there, and never an absence, which would hide a dispatch.
        try plantEnormousRecord(plantedIdentifier(2), under: records,
                                taskBytes: Self.pathologicalRecordBytes)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        let row = try #require(page.row(plantedIdentifier(2)),
                               """
                                   a record too large to read is not a record that never \
                                   existed, and skipping it hides a dispatch: \(page.raw)
                                   """)
        #expect(row["error"] == "unreadable")
        let detail = try #require(row["detail"], "a tagged row with no detail: \(row.fields)")
        #expect(detail.utf8.count <= Self.detailCeiling)
        #expect(page.raw.utf8.count <= Self.pageCeiling,
                "a sixty-four megabyte record produced a \(page.raw.utf8.count) byte page")
        #expect(page.row(plantedIdentifier(1))?["state"] == "succeeded",
                "and the record beside it still came back")
    }

    /// The pre-decode limit itself, spelled here rather than read from the
    /// build. A bound a test takes from the code under test is not a bound.
    private static let projectionLimitBytes = 16 * 1024 * 1024

    /// What a record file actually weighs on disk.
    ///
    /// The exact total is the whole question in the two tests below, so it is
    /// measured rather than reasoned about: a fixture helper whose JSON envelope
    /// changed length would otherwise move the boundary quietly and leave both
    /// tests green about a byte neither of them was on any more.
    private func recordFileBytes(of id: String) throws -> Int {
        let attributes = try FileManager.default
            .attributesOfItem(atPath: recordFile(of: id, under: records).path)
        // `-1` rather than a fatal error, so a record with no size on disk
        // fails the caller's assertion about the byte it is on rather than
        // taking the whole test out on the way to it.
        return (attributes[.size] as? NSNumber)?.intValue ?? -1
    }

    /// The bytes `plantEnormousRecord` spends on everything that is not the
    /// task, measured by planting one with no task and weighing it.
    private func envelopeBytes() throws -> Int {
        let probe = plantedIdentifier(99)
        try plantEnormousRecord(probe, under: records, taskBytes: 0)
        let bytes = try recordFileBytes(of: probe)
        // Taken away again: it is a measurement, not a fixture, and a listing
        // that returned it would be answering about the ruler.
        try uproot(probe, under: records)
        return bytes
    }

    @Test func `a record of exactly the projection limit is projected rather than refused`()
        throws
    {
        // The limit is a CEILING, not a barrier: sixteen megabytes is the
        // largest record a projection will read, and it has to come back as an
        // ordinary row. The sixty-four megabyte fixture above is four times
        // past it, so a build that refused ON the limit — `>=` where `>` is
        // written — passes that one while tagging a record it can read
        // perfectly well as unreadable, which is a dispatch reported as damage.
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "LIST JOURNEY: an ordinary record"),
                  under: records)
        let envelope = try envelopeBytes()
        let taskBytes = Self.projectionLimitBytes - envelope
        try plantEnormousRecord(plantedIdentifier(2), under: records, taskBytes: taskBytes)
        let planted = try recordFileBytes(of: plantedIdentifier(2))
        #expect(planted == Self.projectionLimitBytes, """
        the fixture is not one: it weighs \(planted) bytes rather than the \
        \(Self.projectionLimitBytes) this test exists to sit on
        """)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        let row = try #require(page.row(plantedIdentifier(2)), """
            the record on the limit is not in the listing at all: \(page.raw.prefix(400))
            """)
        #expect(row["error"] == nil, """
        a record ON the limit came back tagged `\(row["error"] ?? "")` — the limit is the \
        largest a projection WILL read, and the byte after it is the first one refused: \
        \(row["detail"] ?? "no detail")
        """)
        // The row's own contents, not merely the absence of a tag: a build that
        // returned an empty row here would satisfy the line above.
        #expect(row["state"] == "succeeded", "\(String(describing: row.fields))")
        #expect(row["task-bytes"] == "\(taskBytes)", """
            the true length of a record on the limit is still said plainly: \
            \(String(describing: row.fields))
            """)
        #expect(row["task-truncated"] == "true", "\(String(describing: row.fields))")
        #expect(page.raw.utf8.count <= Self.pageCeiling,
                "a sixteen megabyte record produced a \(page.raw.utf8.count) byte page")
        #expect(page.row(plantedIdentifier(1))?["state"] == "succeeded",
                "and the record beside it still came back")
    }

    @Test func `a record one byte past the projection limit is unreadable`() throws {
        // The other side of the same byte. Without it the limit could sit
        // anywhere between sixteen and sixty-four megabytes and the test above
        // would not notice.
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "LIST JOURNEY: an ordinary record"),
                  under: records)
        let envelope = try envelopeBytes()
        let taskBytes = Self.projectionLimitBytes + 1 - envelope
        try plantEnormousRecord(plantedIdentifier(2), under: records, taskBytes: taskBytes)
        let planted = try recordFileBytes(of: plantedIdentifier(2))
        #expect(planted == Self.projectionLimitBytes + 1, """
        the fixture is not one: it weighs \(planted) bytes rather than the one byte past \
        \(Self.projectionLimitBytes) this test exists to sit on
        """)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        let row = try #require(page.row(plantedIdentifier(2)), """
            a record too large to read is not one that never existed: \(page.raw.prefix(400))
            """)
        #expect(row["error"] == "unreadable", "\(String(describing: row.fields))")
        #expect(page.row(plantedIdentifier(1))?["state"] == "succeeded",
                "and the record beside it still came back")
    }

    @Test func `a root of nothing but damaged records still advances and ends`() throws {
        // Every existing damage fixture keeps a healthy row beside it, so
        // "the damage did not take the traversal down" has only ever been
        // proven with a survivor to point at. Here there is none: if a damaged
        // row cannot carry the cursor, this stalls or ends early and nothing
        // else is around to disguise it.
        for rank in 1...4 {
            try plantUndecodable(plantedIdentifier(rank), under: records, errorBytes: 64)
        }
        try reserve(plantedIdentifier(5), under: records)
        try plantUnreadable(plantedIdentifier(6), under: records)

        let pages = try everyListedPage(from: try stagedEnvironment(), maxRows: 2)
        let returned = everyListedIdentifier(pages)

        #expect(pages.count == 3, "six damaged records, two a page, three pages: \(pages.count)")
        #expect(returned == (1...6).map(plantedIdentifier),
                "the traversal walked a root it could read nothing in: \(returned)")
        #expect(pages.last?.cursor == nil, "and it ended rather than asking to be continued")
        #expect(pages.allSatisfy { !$0.isError },
                "a page of damaged rows is a page, not a fault: \(pages.map(\.raw))")
        #expect(pages.allSatisfy { page in page.rows.allSatisfy { $0["error"] != nil } },
                "every row here is a tagged one, and none is a silent success")
    }

    @Test func `a preview of multi-byte characters is cut on a character boundary`() throws {
        // Every fixture in this deliverable was ASCII until this one, so a
        // preview cut in the middle of a UTF-8 sequence — the classic bug at
        // this exact boundary — could not be caught by any of them.
        let unit = "日本語🌍"
        let task = String(repeating: unit, count: 4096)
        try plant(PlantedRecord(id: plantedIdentifier(1), task: task), under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)
        let row = try #require(page.row(plantedIdentifier(1)), "\(page.raw)")

        #expect(row["task-bytes"] == "\(task.utf8.count)",
                """
                    the true length is BYTES: this task is \(task.count) characters and \
                    \(task.utf8.count) bytes, and the two are not interchangeable
                    """)
        #expect(row["task-truncated"] == "true")
        let preview = try #require(row.display("task"))
        #expect(!preview.isEmpty)
        #expect(preview.utf8.count <= Self.previewCeiling)
        #expect(!preview.contains("\u{FFFD}"),
                "a sequence was cut in half and rendered as a replacement character")
        #expect(task.hasPrefix(preview),
                "the preview is the opening of the task, whole characters and nothing added")
    }

    @Test func `a page is cut short by its bytes when the row cap is large or absent`() throws {
        // Every bounds case above passes `maxRows: 2`, so the row cap does all
        // the bounding and a build with no byte budget at all passes them.
        // Nothing here names a small cap, so the only thing that can end a page
        // is the budget.
        let task = String(repeating: "M", count: 16 * 1024)
        for rank in 1...Self.manyRecords {
            try plant(PlantedRecord(id: plantedIdentifier(rank), task: task, proven: false),
                      under: records)
        }
        let environment = try stagedEnvironment()

        for cap in [nil, Self.manyRecords] as [Int?] {
            let page = try listedPage(from: environment, maxRows: cap)

            #expect(!page.isError, "\(page.raw)")
            #expect(page.raw.utf8.count <= Self.pageCeiling,
                    """
                        a page with no row cap to stop it came back \(page.raw.utf8.count) \
                        bytes: the budget is the only thing standing between a caller and \
                        every record in the root at once
                        """)
            #expect(!page.rows.isEmpty,
                    "a budget that returns nothing is the stall, not the bound")
            #expect(page.rows.count < Self.manyRecords,
                    "the page was not cut short at all: \(page.rows.count) rows")
            #expect(page.cursor != nil,
                    """
                        a page cut short without a cursor loses every record after it — the \
                        one move round 4 ruled out that leaves no trace
                        """)
        }

        // And the cut is a pause rather than an ending: the next page carries on
        // from where it stopped.
        let first = try listedPage(from: environment)
        let second = try listedPage(from: environment,
                                    after: try #require(first.cursor), maxRows: 2)
        #expect(!second.rows.isEmpty)
        #expect(Set(second.identifiers).isDisjoint(with: Set(first.identifiers)),
                "the page after the budget cut repeated ground the first one covered")
    }

    /// Enough maximum-sized rows that no page budget worth the name can hold
    /// them, whatever the row bound turns out to be.
    private static let manyRecords = 1000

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

        // Existence was the old check here, and `false` on a 1023-byte path
        // passed it. What the flag has to be is TRUE — it says whether the
        // field is the whole of the path, so it is read against the path
        // beside it rather than merely found.
        let atTheLimit = try #require(page.row(plantedIdentifier(7)))
        let limitPath = try #require(atTheLimit.display("workspace"))
        #expect(Self.pathAtThePlatformLimit.hasPrefix(limitPath),
                "the path in the row is the opening of the one that was recorded")
        #expect(atTheLimit["workspace-truncated"]
            == (limitPath == Self.pathAtThePlatformLimit ? "false" : "true"),
                """
                    the flag disagrees with the field beside it: \(limitPath.utf8.count) of \
                    \(Self.pathAtThePlatformLimit.utf8.count) bytes came back
                    """)

        // And one no bound could have carried whole, so there is a case where
        // the answer cannot be `false` for either reason.
        let pastAnyBound = try #require(page.row(plantedIdentifier(10)))
        #expect(pastAnyBound["workspace-truncated"] == "true",
                "four kilobytes of path came back as though it were the whole of it")
        #expect(try #require(pastAnyBound.display("workspace")).utf8.count <= 1024,
                "and what did come back is bounded, at no more than a path can be")
    }
}
//: @use-case:end dispatch.enumeration.no_row_can_be_hidden_by_its_own_size
