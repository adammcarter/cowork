//: @use-case:dispatch.purge.purged_is_not_never_captured_is_not_lost_to_a_crash
import Foundation
import Testing

/// The journey for `dispatch.purge.purged_is_not_never_captured_is_not_lost_to_a_crash`.
///
/// Purge makes a record outlive its own generation, so every reader of a record
/// now has to cope with a generation reference that resolves to nothing. The
/// danger is not the nothing — it is that three different nothings look alike
/// from the outside and a caller acts on each of them differently:
///
/// ```
///   the bytes were kept and the ceiling took them   accept it; they are gone
///   nobody ever kept them                           a build, not a run
///   the owner died before they were written         retrying is pointless
/// ```
///
/// One of those is a decision the machine made on purpose, one is a fact about
/// which build wrote the record, and one is a loss. Collapsing them into "no
/// output" would be the cheapest possible answer and a lie, which is the exact
/// failure the whole retention design exists to avoid.
@Suite
struct HavingNoBytesStaysSeveralAnswersJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `purged, never captured and lost with the owner stay three answers`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("loiterer-pids")
        let environment = try stage.configured(
            stage.backend("filler", running: try stage.script("filler", noisyWorker(lines: 1200)))
                + stage.backend("loiterer", running: try stage.script("loiterer", """
                printf 'PURGE JOURNEY: read into memory and never sealed\\n'
                \(loiteringWorker(recording: pids))
                """))
                + sealedCeiling(262_144))

        // ONE — the owner dies holding the bytes. Terminated rather than
        // drained, so nothing is sealed and the records are left exactly as an
        // outright kill would leave them.
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "PURGE JOURNEY: speak, then loiter", "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)
        let lost = identifier(held[2])
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }

        // TWO — a record from a build that captured nothing at all. Planted,
        // because no build here can still write one and the records on a user's
        // disk long outlive the build that wrote them.
        let legacy = try plant(PlantedRecord(id: plantedIdentifier(1),
                                             backend: "filler",
                                             task: "PURGE JOURNEY: written before capture existed"),
                               under: records)

        // THREE — kept, sealed, and then taken by the ceiling.
        let filled = try ranInOrder(4, to: "filler", in: environment)
        let purged = filled[0]

        let answers = try [purged, legacy, lost].map {
            try outputPage(from: environment, id: $0, source: "stdout")
        }

        #expect(answers[0].state == "purged", """
        the generation the ceiling should have reclaimed is still readable, so there is no \
        purged answer to keep apart from the other two: \(answers[0].summary)
        """)
        #expect(answers[0].reason == "generation_deleted", "\(answers[0].summary)")
        #expect(answers[1].state == "legacy_not_captured", "\(answers[1].summary)")
        #expect(answers[2].state == "unavailable", "\(answers[2].summary)")
        #expect(answers[2].reason == "owner_lost_before_seal", "\(answers[2].summary)")

        let words = answers.map { $0.state ?? "absent" }
        #expect(Set(words).count == 3, """
        three different losses came back wearing the same word — \(words). a caller retries \
        one of these, files a bug about another and accepts the third.
        """)
        for answer in answers {
            #expect(answer.state != "available", "\(answer.summary)")
            #expect(answer.bytes == nil, """
            a page of bytes came back for a channel with no generation to read: \(answer.summary)
            """)
        }
        #expect(canaryIsAbsent)
    }

    @Test func `a purged generation is never reported as an empty transcript`() throws {
        // The cheapest wrong answer, and the one that costs a caller the most:
        // zero bytes and a complete-looking page says the worker was silent,
        // which is a fact about the WORKER. Nothing here is a fact about the
        // worker.
        let environment = try stage.configured(
            stage.backend("quiet", running: try stage.script("quiet", noisyWorker(lines: 1200)))
                + sealedCeiling(262_144))
        let filled = try ranInOrder(4, to: "quiet", in: environment)

        let page = try outputPage(from: environment, id: filled[0], source: "stdout")
        #expect(page.state == "purged", "nothing was reclaimed: \(page.summary)")
        #expect(page.bytesRetained == nil, """
        a retained-byte count for a generation that is not on the disk. any number here was \
        invented after the fact: \(page.summary)
        """)
        #expect(page.cursor == nil, """
        a continuation into bytes that are gone. its absence is how a traversal ENDS, and \
        offering one here invites a caller to follow it: \(page.summary)
        """)
    }
}
//: @use-case:end dispatch.purge.purged_is_not_never_captured_is_not_lost_to_a_crash
