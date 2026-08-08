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
            { _ in .call(id: 2, "dispatch",
                         ["task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "status", ["id": identifier(replies[2])])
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
            { _ in .call(id: 2, "dispatch",
                         ["task": "never delivered", "backend": "absent", "workspace": NSNull()]) },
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
}
