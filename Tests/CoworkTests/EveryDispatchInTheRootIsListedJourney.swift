//: @use-case:dispatch.enumeration.every_dispatch_in_the_records_root_is_listed
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.every_dispatch_in_the_records_root_is_listed`.
///
/// The row claims a caller holding no identifier can still find the work: every
/// dispatch in the records root, live or ended, started by this cowork or by one
/// that died before it.
///
/// The last part is the whole reason the scope was widened. Three design rounds
/// scoped `list` to the current process's own dispatches, which is not the tool
/// ADR 016 clause 2 accepted and would have left a dead server's records
/// invisible to its replacement — leaving the tool with no crash-recovery value
/// at all, which is precisely what clause 9 sends a caller to it for.
///
/// Nothing below the transport can answer that. A store instance sharing a
/// process with its writer is answering from the memory that wrote the record,
/// and the claim is about a process holding none of it. So one real cowork
/// writes, it goes, and a second real cowork reads.
@Suite
struct EveryDispatchInTheRootIsListedJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
    }

    @Test func `a dispatch written by a cowork that has gone is listed by the next one`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))

        // One process, which ends when `converse` finishes with it.
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "LIST JOURNEY: say something inert",
                          "backend": "list_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])
        #expect(try #require(ran[3]).text.contains("state: succeeded"),
                "the first process really did record an ending, so there is something to find")

        // Another process entirely, which was not running when that was written.
        let page = try listedPage(from: environment)

        let found = try #require(page.row(id),
                                 """
                                     a replacement cowork could not see its predecessor's \
                                     work, which is the only reason this tool exists: \
                                     \(page.raw)
                                     """)
        #expect(found.display("backend") == "list_journey_talker")
        #expect(found["state"] == "succeeded")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `a row carries enough to recognise work no identifier was kept for`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let granted = URL(fileURLWithPath: stage.path("granted"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
        let task = "LIST JOURNEY: port the parser"

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "list_journey_talker",
                          "workspace": granted.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])

        let page = try listedPage(from: environment)
        let found = try #require(page.row(id), "the dispatch is not in the listing: \(page.raw)")

        #expect(found.display("backend") == "list_journey_talker",
                "which backend it went to is half of recognising it")
        #expect(found["state"] == "succeeded")
        #expect(found.display("task")?.contains("port the parser") == true,
                "a row with no task in it is a row nobody can recognise their own work in")
        #expect(found["task-bytes"] == String(task.utf8.count),
                "the TRUE length, said plainly beside the preview rather than implied by it")
        #expect(found["task-truncated"] == "false",
                "and whether the preview is the whole of it")
        #expect(found.display("workspace") == granted.path)
        #expect(found["workspace-truncated"] == "false",
                "a path well inside the bound is the whole of it, and the row says which")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    /// Four identifiers whose byte order is not the order anything else puts
    /// them in.
    ///
    /// Ranks alone cannot test this claim. `plantedIdentifier(_:)` is
    /// zero-padded hexadecimal of a fixed width, which sorts identically by
    /// bytes, by value and by any locale's rules — so ranks 2, 4, 7 and 9 are
    /// green for an implementation sorting by anything monotonic at all. Case is
    /// what discriminates: the bytes put `B` (`0x42`) before `a` (`0x61`), while
    /// a case-insensitive, localized or hexadecimal-value order puts `a` first.
    ///
    /// Both cases really do occur in one root. Cowork mints identifiers from
    /// `UUID().uuidString`, which is uppercase; every fixture in these journeys
    /// is lower.
    private static let inByteOrder = ["0000000B", "0000000a", "0000001A", "0000002b"]

    @Test func `the traversal order is lexical over identifiers rather than chronological`() throws {
        // Planted out of order on purpose: the order under test is over the
        // identifiers, and nothing about it may be read as chronology. A store
        // written in creation order could pass a sortedness check by accident.
        for body in ["0000001A", "0000002b", "0000000a", "0000000B"] {
            try plant(PlantedRecord(id: plantedIdentifier(body: body),
                                    task: "LIST JOURNEY: planted \(body)"), under: records)
        }

        let returned = everyListedIdentifier(try everyListedPage(from: try stagedEnvironment()))

        #expect(returned == Self.inByteOrder.map { plantedIdentifier(body: $0) },
                """
                    the traversal order is lexical over the identifier's BYTES — a locale's \
                    alphabetical order, a case-insensitive one and the hexadecimal value all \
                    put \(Self.inByteOrder[1]) first: \(returned)
                    """)
    }

    @Test func `a name that could never be an identifier is not a dispatch and is not a row`()
        throws
    {
        // Both cases cowork's own identifiers come in, so the good rows are not
        // accidentally the only shape a validator was written for.
        let real = [plantedIdentifier(body: "0000000A"), plantedIdentifier(1)]
        for id in real {
            try plant(PlantedRecord(id: id, task: "LIST JOURNEY: a real dispatch"), under: records)
        }
        // The longest name this filesystem will take. `id` is the ONE field the
        // row table declares fixed, so a directory name carried into it defeats
        // the page bound through the field that was supposed to be beyond
        // question.
        try plantStrayDirectory(named: longestNameThisFilesystemAllows, under: records)
        try plantStrayDirectory(named: "d_not-a-uuid-at-all", under: records)
        try plantStrayDirectory(named: "notes-somebody-left-here", under: records)
        // A dispatch-shaped name that is a FILE. A dispatch is a directory, and
        // a reader that decides on the name alone reads this as one.
        try plantStrayFile(named: plantedIdentifier(2), under: records)

        let page = try listedPage(from: try stagedEnvironment(), maxRows: 20)

        #expect(page.identifiers.sorted() == real.sorted(),
                "something that is not a dispatch became a row: \(page.raw)")
        #expect(page.rows.allSatisfy { $0.id.utf8.count == 38 },
                "an identifier is `d_` and a UUID, and the row table says so in bytes")
        #expect(!page.raw.contains("zzzz"),
                "a 255-byte directory name reached the row it was supposed to be bounded out of")
    }

    @Test func `a dispatch nobody put anywhere says so rather than leaving the field out`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stagedEnvironment()

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "LIST JOURNEY: run me nowhere in particular",
                          "backend": "list_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])

        let page = try listedPage(from: environment, maxRows: 20)
        let found = try #require(page.row(id), "the dispatch is not in the listing: \(page.raw)")

        // `Status.rendered`'s own words, deliberately. Applying no
        // directory-changing action is a choice somebody made, and it is not
        // `unconfined` — which would describe an authority cowork established
        // nothing about.
        #expect(found.display("workspace") == "none applied",
                "an absent line reads as a workspace nobody recorded: \(page.raw)")
        #expect(found["workspace-truncated"] == "false",
                "and nothing was cut from a field with nothing in it")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.enumeration.every_dispatch_in_the_records_root_is_listed
