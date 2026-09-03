//: @use-case:dispatch.enumeration.a_row_is_metadata_and_never_a_transcript
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_row_is_metadata_and_never_a_transcript`.
///
/// Two things are kept out of a list row on purpose. A transcript, because
/// `status` reads one dispatch in full and `output` reads its text; and
/// `verdict.diagnostics`, because it is an unbounded array of unbounded strings
/// and an unbounded field inside a paged row is the dead end four design
/// versions died in.
///
/// Absence is a hard thing to prove honestly — a row missing a transcript
/// because nothing recorded one proves nothing at all. So both are read back
/// through `status` for the same identifiers in the same journey: the transcript
/// and the diagnostic are demonstrably there, and demonstrably not in the row.
/// That is the difference between a decision that was made and evidence that is
/// missing.
@Suite
struct ARowIsMetadataAndNeverATranscriptJourney {
    private let stage: JourneyStage

    /// Said by a worker and never by a task, so finding it in a row can only
    /// mean a transcript reached one.
    private static let spoken = "LIST JOURNEY: THE WORKER SAID THIS"

    init() throws {
        stage = try JourneyStage()
    }

    /// One dispatch that ends with something to say, and one that ends with a
    /// diagnostic. Returns their identifiers and the environment they live in.
    private func twoEndings() throws -> (spoke: String, cancelled: String,
                                         environment: [String: String], pids: String) {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf '\(Self.spoken)\\n'"))
                + stage.backend("list_journey_loiterer",
                                running: try stage.script("loiterer",
                                                          loiteringWorker(recording: pids))))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "LIST JOURNEY: speak up", "backend": "list_journey_talker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "LIST JOURNEY: loiter until stopped",
                          "backend": "list_journey_loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 5, "dispatch_cancel", ["id": identifier(replies[4])])
            },
        ], environment: environment)

        return (identifier(ran[2]), identifier(ran[4]), environment, pids)
    }

    @Test func `no transcript appears in a list row`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let (spoke, _, environment, pids) = try twoEndings()
        defer { stopSurvivors(processesRecorded(in: pids)) }

        let page = try listedPage(from: environment, maxRows: 20)
        #expect(page.row(spoke) != nil, "the dispatch is not in the listing at all: \(page.raw)")
        #expect(!page.raw.contains(Self.spoken),
                """
                    what a worker said is read with `status` or `output`, on purpose — a \
                    listing that carries every worker's words is an unbounded page and a \
                    bulk disclosure at once
                    """)

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": spoke])],
                           environment: environment)
        #expect(spokenOnStdout(try #require(read[2]).text).contains(Self.spoken),
                """
                    and the transcript really is recorded, so its absence above is a \
                    decision rather than nothing having been kept
                    """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `no verdict diagnostic appears in a list row`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let (_, cancelled, environment, pids) = try twoEndings()
        defer { stopSurvivors(processesRecorded(in: pids)) }

        let page = try listedPage(from: environment, maxRows: 20)
        let row = try #require(page.row(cancelled),
                               "the cancelled dispatch is not in the listing: \(page.raw)")
        #expect(row["state"] == "cancelled", "it ended the way this test needs it to have ended")
        #expect(!page.raw.contains("cancelled.requested"),
                "an unbounded array of unbounded strings has no place in a bounded row")
        #expect(page.rows.allSatisfy({ $0["detail"] == nil || $0["error"] != nil }),
                """
                    the only bounded detail a row carries belongs to a record cowork could \
                    not read, never to a verdict
                    """)

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": cancelled])],
                           environment: environment)
        #expect(try #require(read[2]).text.contains("diagnostic: cancelled.requested"),
                "and the diagnostic really is recorded, so its absence above is a decision")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.enumeration.a_row_is_metadata_and_never_a_transcript
