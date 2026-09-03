import Foundation
import Testing

/// The journey for `dispatch.observe.what_cowork_has_not_looked_at_says_so`.
///
/// The row claims cowork never fills absent evidence in with success. A
/// question nobody has finished asking reads `pending`; one closed without
/// being asked reads `unchecked`; and a caller waits on the first and not the
/// second, so collapsing them would leave a client either polling for ever or
/// trusting a check that never happened. There is deliberately no `clean` for
/// containment anywhere in this build, because nothing here performs the
/// discovery a clean result would rest on.
///
/// It needs a real worker for a plain reason: `pending` and `unchecked` are the
/// same dispatch at two different moments, and there is no such thing as a
/// moment DURING a stub.
///
/// One of the row's outcomes is NOT proven here, and it is a disagreement
/// rather than an omission. The row says whether the worker's streams were seen
/// to end is its own field and is what tells "cowork watched this worker" from
/// "nobody looked". That field exists on the record and `status` never renders
/// it, so no caller can read it and no journey through these tools can show it.
@Suite
struct UnestablishedFactsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `an open question reads pending and a closed one reads unchecked`() throws {
        let environment = try stage.configured(
            stage.backend("deliberate", running: try stage.script("deliberate", """
            sleep 3
            printf 'eventually'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "take a moment", "backend": "deliberate",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": identifier(replies[2])]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let live = try #require(replies[3]).text
        #expect(live.contains("containment: pending"),
                "nobody has finished with it, so the question is still open")
        #expect(live.contains("output: pending"),
                "and nothing has drained yet either")

        let settled = try #require(replies[4]).text
        #expect(settled.contains("containment: clean"),
                "closed and SURVEYED — the ending ran the discovery and found nothing of its own")
        #expect(settled.contains("output: complete"),
                "which is a finished answer, and not the same as no transcript being present")
    }

    @Test func `a verdict carries how much it is worth rather than leaving it to be inferred`()
        throws
    {
        // Two endings, of two different strengths, from two workers that both
        // exited zero. Without the provenance a caller would have to read the
        // prose to know whether cowork measured this or was told it.
        let declared = try stage.script("declared", """
        printf '%s' '{"stop":"blocked","reason":"no credential","token":"'"$COWORK_DECLARE_TOKEN"'"}' \
        > "$COWORK_DECLARE_PATH"
        exit 0
        """)
        let environment = try stage.configured(
            stage.backend("measured", running: try stage.script("measured", "exit 0"))
            + stage.backend("spoken", running: declared))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "just finish", "backend": "measured", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say why you stopped", "backend": "spoken",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[3]), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(try #require(replies[4]).text.contains("verdict: succeeded (exit_code_only)"),
                "read off an exit status, and it says so")
        #expect(try #require(replies[5]).text.contains("verdict: blocked (declared)"),
                "the worker's own account, which is worth more")
    }

    // MARK: Settlement is READ, and the two arms above cannot tell

    @Test func `a settled ending with no transcript at all still reads complete`() throws {
        // The arm at the top of this file walks a dispatch that drains
        // normally, and along that path "the settlement says complete" and
        // "there is a transcript" are the same fact — the record's own
        // transition sets one from the other. So a build that stopped READING
        // the settlement and started INFERRING it from whether a transcript is
        // present gives an identical answer at every step, and this row stays
        // green with the rule gone.
        //
        // Owner loss is where the two facts come apart, and it is not exotic:
        // when a cowork process is killed, the next one settles the dispatch it
        // left behind WITHOUT a transcript, because the process that would have
        // drained the worker is gone and no transcript is ever coming. The
        // record is complete and empty at the same time.
        //
        // Inferring from the transcript reports that as `pending`, and pending
        // is an instruction: it tells a caller that evidence is still on its
        // way and to ask again. Here nothing is on its way, and a client
        // obeying the word polls for ever over a dispatch nobody will ever
        // settle again.
        let pids = stage.path("worker-pids")
        let records = URL(fileURLWithPath: stage.path("dispatches"))
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        // Signalled, not drained: a cowork that is killed writes no ending and
        // stops no worker, which is the only starting position where a later
        // process has something to reconcile.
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

        // A second cowork over the same root: it holds none of the first one's
        // memory and has only the records to go on.
        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let reconciled = try #require(later[2]).text

        #expect(reconciled.contains("state: cancelled"),
                "the owner was lost, so this is the record the rest of the arm is about")

        // The two facts, shown to disagree before anything is concluded from
        // them. Without this the assertion below could pass on a dispatch that
        // simply drained normally, and would prove nothing at all.
        let stored = try #require(storedRecord(id, under: records),
                                  "the record is not on disk, so nothing below is about it")
        #expect(stored["output"] == nil, """
        this dispatch has a transcript, so `complete` and `a transcript is present` still agree \
        here and this arm cannot tell a read settlement from an inferred one: \(stored.keys)
        """)

        #expect(reconciled.contains("output: complete"), """
        a settled ending with no transcript read as something other than `complete`. The \
        settlement is a fact the record CARRIES; deriving it from whether a transcript is \
        present makes a finished dispatch look unfinished for ever, because the process that \
        would have drained it is exactly the one that died: \(reconciled.prefix(600))
        """)
        #expect(!reconciled.contains("output: pending"), """
        `pending` tells a caller to ask again. Nothing is coming: \(reconciled.prefix(600))
        """)
    }
}
