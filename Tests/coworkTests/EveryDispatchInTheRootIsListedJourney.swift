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

    @Test func `a dispatch written by a cowork that has gone is listed by the next one`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))

        // One process, which ends when `converse` finishes with it.
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "LIST JOURNEY: say something inert",
                          "backend": "list_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
        ], environment: environment)
        let id = try #require(ran[2]).text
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
        #expect(found["backend"] == "list_journey_talker")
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
            { _ in .call(id: 2, "dispatch",
                         ["task": task, "backend": "list_journey_talker",
                          "workspace": granted.path]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
        ], environment: environment)
        let id = try #require(ran[2]).text

        let page = try listedPage(from: environment)
        let found = try #require(page.row(id), "the dispatch is not in the listing: \(page.raw)")

        #expect(found["backend"] == "list_journey_talker",
                "which backend it went to is half of recognising it")
        #expect(found["state"] == "succeeded")
        #expect(found["task"]?.contains("port the parser") == true,
                "a row with no task in it is a row nobody can recognise their own work in")
        #expect(found["task-bytes"] == String(task.utf8.count),
                "the TRUE length, said plainly beside the preview rather than implied by it")
        #expect(found["task-truncated"] == "false",
                "and whether the preview is the whole of it")
        #expect(found["workspace"] == granted.path)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `the traversal order is lexical over identifiers rather than chronological`() throws {
        // Planted out of order on purpose: the order under test is over the
        // identifiers, and nothing about it may be read as chronology. A store
        // written in creation order could pass a sortedness check by accident.
        for rank in [7, 2, 9, 4] {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "LIST JOURNEY: planted \(rank)"), under: records)
        }
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))

        let returned = everyListedIdentifier(try everyListedPage(from: environment))

        #expect(returned == [2, 4, 7, 9].map(plantedIdentifier),
                "the traversal order is lexical over opaque identifiers: \(returned)")
    }
}
//: @use-case:end dispatch.enumeration.every_dispatch_in_the_records_root_is_listed
