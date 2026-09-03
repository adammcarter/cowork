import Foundation
import Testing

/// The journey for
/// `dispatch.lifecycle.the_window_before_a_worker_exists_is_its_own_state`.
///
/// The row claims a dispatch that has been written down and handed to nobody
/// says exactly that, rather than claiming to be running — because a crash there
/// and a crash mid-run call for opposite responses, and only one of them is safe
/// to retry.
///
/// It has to be a real run, and the window has to be caught where it exists. The
/// caller cannot ask about it: `queued` is over before `dispatch` has answered,
/// so by the time an identifier is in a caller's hands there is nothing left to
/// ask about. The record on disk is the surface the row is actually about — it
/// is what a reconciling process would read after a crash — so that is where
/// this watches.
///
/// Two outcomes are NOT proven here. That starting is one-way — a running
/// dispatch never rewound, a settled one never reopened — has no route through
/// the transport, because no tool asks for either; it is pinned below in
/// `DispatchRecordsTests`. And that a dispatch which never started ends `failed`
/// is proven in `TheLaunchWindowNamesUncertaintyJourney`, where the launch that
/// fails actually happens.
@Suite
struct TheQueuedWindowJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a dispatch written down and handed to nobody reads as queued, and then as running`()
        throws
    {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        // Watching starts before the dispatch does, because the window closes as
        // soon as the launch is authorised — a watcher started afterwards would
        // report that the state does not exist, which is a fact about the
        // watcher.
        let caught = watchRecords(under: records, forText: "\"state\":\"queued\"")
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
        let queued = try #require(caught.text,
                                  "the queued record was never seen, so this proved nothing")

        #expect(queued.contains("\"state\":\"queued\""),
                "written down, and claiming nothing about a worker")
        #expect(!queued.contains("\"verdictState\""),
                "nothing has ended it either")
        #expect(queued.contains("\"task\":\"loiter\""),
                "the task is on the record before anything has been handed it")
        // Decoded rather than merely matched, because the row's claim is that a
        // durable store reads this window BACK — the evidence a reconciliation
        // depends on must survive being written, not just be produced.
        let read = try JSONSerialization.jsonObject(with: Data(queued.utf8)) as? [String: Any]
        #expect(read?["state"] as? String == "queued")
        #expect(read?["settlement"] as? String == "pending")
        #expect(read?["containment"] as? String == "pending")

        #expect(try #require(held[3]).text.contains("state: running"),
                "and it becomes running once something has genuinely been handed the task")
        #expect(processesRecorded(in: pids).contains { stillRunning($0) },
                "which is a worker that exists, not a state somebody assigned")
    }
}
