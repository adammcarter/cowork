import Foundation
import Testing

/// The journey for
/// `dispatch.lifecycle.a_dispatch_whose_owner_disappeared_ends_cancelled_rather_than_failed`.
///
/// The row claims that work whose cowork process is gone ends `cancelled` and
/// never `failed`, carries which process was lost, and says out loud that
/// containment and the stream's end were never checked — and that a terminal
/// dispatch whose evidence never arrived is settled too, so a caller waiting on
/// it stops waiting.
///
/// It needs a real process because the claim is about a process dying. A cowork
/// that is signalled runs none of its departure: no ending is claimed, no worker
/// is stopped, and the record is left exactly as an outright kill would leave it
/// — which is the only starting position from which the later process's
/// reconciliation means anything. Nothing below the transport can produce that,
/// because below the transport there is no process to lose.
///
/// One outcome is NOT proven here. Whether a record whose owner is still alive
/// is passed over is a claim about the sweep's restraint rather than about owner
/// loss; it is proven in `LiveOwnersRecordIsNobodyElsesJourney`.
@Suite
struct OwnerLossEndsCancelledJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a live dispatch whose owner is gone ends cancelled, naming the process that was lost`()
        throws
    {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        // The session is ended by a signal rather than by closing the pipe, and
        // that is the whole setup: a signalled cowork writes no ending, stops no
        // worker and leaves its records claiming to be running. Draining instead
        // would test the departure, which is a different row.
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(held[2])
        #expect(try #require(held[3]).text.contains("state: running"),
                "there was live work to lose, which is what makes the rest mean anything")

        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }
        #expect(orphans.contains { stillRunning($0) },
                "the worker outlived its cowork, so nobody watched this dispatch end")

        // A second cowork over the same root, which is the actor the row is
        // about: it holds none of the first one's memory and has only the
        // records to go on.
        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let reconciled = try #require(later[2]).text

        #expect(reconciled.contains("state: cancelled"),
                "no worker outcome was observed at all; `failed` would describe something nobody saw")
        #expect(reconciled.contains("verdict: cancelled (exit_code_only)"))
        #expect(reconciled.contains("diagnostic: owner-lost"))
        #expect(reconciled.contains("diagnostic: epoch=e_"),
                "the record says what happened TO it, rather than implying somebody watched it end")
        #expect(reconciled.contains("containment: unchecked"),
                "nobody looked for survivors, and saying so is not the same as saying there were none")

        let stored = try #require(storedRecord(id, under: records))
        #expect(stored["sawEOF"] as? String == "unknown",
                "the stream's end is a thing nobody watched for either")
    }

    @Test func `an ending whose evidence never arrived is settled by the next process, evidence intact`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'the tea is cold\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "speak", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let id = identifier(ran[2])
        #expect(try #require(ran[3]).text.contains("state: succeeded"))

        // The record is put back into the state an owner that died between the
        // ending and the transcript would have left it in. There is no way to
        // hold a real cowork inside that window from outside it — the window is
        // one guardian call wide — so the state it leaves behind is written
        // instead, and it is the state, not the route to it, that the row is
        // about.
        var stored = try #require(storedRecord(id, under: records))
        #expect(stored["settlement"] as? String == "complete",
                "it really did settle first, so the edit below removes something that was there")
        stored["settlement"] = "pending"
        try JSONSerialization.data(withJSONObject: stored, options: [.sortedKeys])
            .write(to: recordFile(of: id, under: records))

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let reconciled = try #require(later[2]).text

        #expect(reconciled.contains("state: succeeded"),
                "the ending that won is not revisited; only its evidence was outstanding")
        #expect(reconciled.contains("output: complete"),
                "a caller waiting on this resumes, rather than waiting for an owner that is not coming back")
        #expect(spokenOnStdout(reconciled).contains("the tea is cold"),
                "settling an abandoned record does not destroy the evidence it exists to preserve")
    }
}
