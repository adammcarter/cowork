import Foundation
import Testing

/// The journey for
/// `dispatch.lifecycle.the_launch_window_names_uncertainty_rather_than_progress`.
///
/// The row claims the gap between authorising a launch and knowing what came of
/// it is a state of its own, and that it means NOBODY KNOWS YET — not `queued`,
/// which would say no worker holds the task, and not `running`, which would say
/// one does. For a CLI backend the task travels in argv, so the spawn IS the
/// disclosure, and inside that window both of the neighbouring answers are
/// untrue.
///
/// Only a real run has the window at all. Below the transport there is no spawn
/// to be uncertain about. And the window cannot be observed by asking cowork,
/// because it is over before `dispatch` has answered — so it is caught on the
/// record, which is exactly the surface a process reconciling after a crash
/// would read.
///
/// Two outcomes are NOT proven here. That a second authorisation for one
/// dispatch installs nothing has no route through the transport — a caller
/// cannot ask for one — and neither has claiming each of the six endings from
/// inside the window; both are pinned in `DispatchRecordsTests`, where a state
/// can be held open. What IS shown is the ending the window really reaches in a
/// live run: a launch that was watched to fail.
@Suite
struct TheLaunchWindowNamesUncertaintyJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `the window between authorising a launch and registering one is its own state`()
        throws
    {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let caught = watchRecords(under: records, forText: "\"state\":\"launching\"")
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

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let launching = try #require(caught.text,
                                     "the launch window was never seen, so this proved nothing")

        #expect(!launching.contains("\"state\":\"queued\""),
                "`queued` would claim nobody holds the task, and by now somebody may")
        #expect(!launching.contains("\"state\":\"running\""),
                "`running` would claim somebody does, and nobody has said so yet")
        #expect(!launching.contains("\"verdictState\""),
                "and it is not an ending — uncertainty is not a way for a dispatch to finish")

        #expect(try #require(held[3]).text.contains("state: running"),
                "it becomes running when a spawn is registered, and by no other route")
    }

    @Test func `a launch watched to fail ends the dispatch failed, claiming no worker ever existed`()
        throws
    {
        // A backend naming an executable that is not there. The spawn fails
        // outright, which is the one way a launch failure is OBSERVED rather
        // than guessed at by a later process.
        let environment = try stage.configured("""
        [cli.absent]
        executable = "/nonexistent/cowork-journey/no-such-worker"
        args = ["{task}"]
        task_delivery = "argv"

        """)

        let refused = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "never delivered", "backend": "absent", "workspace": NSNull()]) },
        ], environment: environment)

        let answer = try #require(refused[2])
        #expect(answer.isError)
        #expect(answer.text.contains("the worker could not be started"))

        // The identifier is not handed back on this path, so the record is found
        // where a later reader would find it. It is the only dispatch in this
        // store, which is what makes that unambiguous.
        let directories = dispatchDirectories(under: records)
        #expect(directories.count == 1)
        let id = try #require(directories.first).lastPathComponent
        let stored = try #require(storedRecord(id, under: records))

        #expect(stored["state"] as? String == "failed",
                "a dispatch nothing is coming back for is ended, not left waiting for ever")
        #expect((stored["verdictDiagnostics"] as? [String])?.contains("launch.failed") == true,
                "and it says the LAUNCH failed, rather than describing a worker nobody saw")
        #expect(stored["containment"] as? String == "unchecked")
        #expect(stored["sawEOF"] as? String == "unknown",
                "nothing was spawned, so there was no stream to watch end")
    }

    @Test func `a dispatch caught mid launch by a lost owner ends cancelled rather than staying there`()
        throws
    {
        // The OTHER ending the window really reaches, and the one that keeps it
        // from being a trap. ADR 018 clause 1 lets `launching` end `failed`,
        // `cancelled` or `timed_out` and no other way; a lost owner is the
        // middle one, because no worker outcome was observed at all and for a
        // record caught mid-launch cowork does not even know whether a spawn
        // happened. A build whose window could not end `cancelled` leaves this
        // record `launching` for ever — a live state with no live process, which
        // no later sweep can settle and no `wait` can ever return from.
        //
        // The window cannot be held open from outside: it is over before
        // `dispatch` answers, which is what the two tests above are built
        // around. So the record is put back into the state a process that died
        // inside it would have left behind, and it is the STATE rather than the
        // route to it that the ending is about — the same seam, for the same
        // reason, that `OwnerLossEndsCancelledJourney` uses to stage a settled
        // record whose evidence never arrived.
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        // `converse` ends the session with a signal, which runs none of cowork's
        // departure: no ending is claimed, no worker is stopped, and the record
        // is left exactly as an outright kill would leave it.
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
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }
        #expect(try #require(held[3]).text.contains("state: running"),
                "there was live work to lose, which is what makes the rest of this mean anything")
        #expect(orphans.contains { stillRunning($0) },
                "the worker outlived its cowork, so nobody watched this dispatch end")

        var stored = try #require(storedRecord(id, under: records))
        #expect(stored["state"] as? String == "running", """
        it really did leave the window, so the edit below puts it back into one rather than \
        asserting about a state this record was already in
        """)
        #expect(stored["verdictState"] as? String == nil,
                "and nothing had ended it, which is the whole of what the window claims")
        stored["state"] = "launching"
        try JSONSerialization.data(withJSONObject: stored, options: [.sortedKeys])
            .write(to: recordFile(of: id, under: records))

        // A second cowork over the same root: it holds none of the first one's
        // memory and has only the record to go on, which is exactly the reader
        // the launch window exists for.
        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        let reconciled = try #require(later[2]).text

        #expect(reconciled.contains("state: cancelled"), """
        a dispatch caught mid-launch by a lost owner was not ended. `launching` means nobody \
        knows yet, and after the process answerable for it has gone nobody ever will — a record \
        left there is a live state with no live process, and a caller waiting on it waits for \
        ever: \(reconciled)
        """)
        #expect(!reconciled.contains("state: launching"), """
        and it is not still sitting in the window it was caught in: \(reconciled)
        """)
        #expect(reconciled.contains("diagnostic: owner-lost"), """
        ended for the reason that is true — the process answerable for it went — rather than as \
        a launch somebody watched fail: \(reconciled)
        """)
        #expect(storedRecord(id, under: records)?["state"] as? String == "cancelled", """
        and the ending is on the disk, where the next reader finds it: \
        \(String(describing: storedRecord(id, under: records)?["state"]))
        """)
    }
}
