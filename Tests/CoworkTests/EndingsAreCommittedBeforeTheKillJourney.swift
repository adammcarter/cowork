import Foundation
import Testing

/// The journey for
/// `dispatch.lifecycle.every_ending_cowork_causes_is_committed_before_it_signals_anything`.
///
/// The row claims that cancellation, the ceiling and cowork's own departure all
/// share one protocol: write the ending down, and only then kill. What a caller
/// reads back is therefore the ending cowork decided, and never the exit that
/// cowork's own signal produced.
///
/// It cannot be shown without real processes, because the untruth it prevents
/// only exists where there is a real signal and a real exit status to be
/// confused by it. A worker that is stopped by SIGTERM exits non-zero; if the
/// ordering were the other way round, every one of these dispatches would read
/// `failed` and the record would blame the worker for something cowork did.
///
/// The last test is the inverse and is the sharpest of them: an ending that
/// could not be written down authorises no kill at all, because a worker stopped
/// on an ending nobody can read back is the same untruth turned inside out.
@Suite
struct EndingsAreCommittedBeforeTheKillJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a dispatch stopped on request ends cancelled, never as the worker's failure`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let stopped = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let workers = processesRecorded(in: pids)
        defer { stopSurvivors(workers) }
        let read = try #require(stopped[3]).text

        #expect(read.contains("state: cancelled"))
        #expect(!read.contains("state: failed"),
                "the worker was killed by cowork's own signal; publishing that as its failure is the untruth")
        #expect(read.contains("diagnostic: cancelled.requested"),
                "and the record says who asked")
        #expect(allGone(workers), "the ending was written down first, and then carried out")
    }

    @Test func `a dispatch that runs past its ceiling ends timed out, as a deadline and not a signal`()
        throws
    {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("slow", running: try stage.script("slow", loiteringWorker(recording: pids)),
                          ceilingSeconds: 1))

        let overran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "run too long", "backend": "slow", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 25]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let read = try #require(overran[3]).text

        #expect(read.contains("state: timed_out"),
                "the ceiling ends the dispatch cowork's way, exactly as a cancellation does")
        #expect(read.contains("diagnostic: deadline"),
                "and names the limit that was reached rather than the mechanism used to enforce it")
        #expect(!read.contains("state: failed"))
    }

    @Test func `a worker that finished well inside its ceiling keeps its own outcome`() throws {
        let environment = try stage.configured(
            stage.backend("prompt", running: try stage.script("prompt", "printf 'in good time\\n'"),
                          ceilingSeconds: 30))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "be quick", "backend": "prompt", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 25]) },
        ], environment: environment)

        let read = try #require(ran[3]).text
        #expect(read.contains("state: succeeded"),
                "a timeout claimed over a worker that finished in time states something untrue about work that was fine")
        #expect(!read.contains("diagnostic: deadline"))
        #expect(spokenOnStdout(read).contains("in good time"))
    }

    @Test func `cowork leaving ends what it is holding its own way too`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        // Ended by closing the pipe, which is how a real client leaves. A signal
        // would run none of the departure, and the departure is what is under
        // test.
        let departure = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { _ in
                _ = processesRecorded(in: pids)
                return .notification(method: "notifications/initialized")
            },
        ], environment: environment)

        let id = identifier(departure.replies[2])
        #expect(departure.exitStatus == 0)
        #expect(allGone(processesRecorded(in: pids)))

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let after = try #require(read[2]).text
        #expect(after.contains("state: cancelled"))
        #expect(after.contains("diagnostic: cancelled.shutdown"),
                "the third route, ending the dispatch cowork's way and saying which way that was")
        #expect(!after.contains("state: failed"))
    }

    @Test func `an ending that cannot be written down kills nothing at all`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let refused = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                // The dispatch's own home made read-only, so the ending cannot
                // be staged into it. Nothing is destroyed and nothing outside
                // this journey's temporary store is touched; the record already
                // there is left exactly as it is.
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o500],
                    ofItemAtPath: records.appendingPathComponent(identifier(replies[2])).path)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(refused[2])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: records.appendingPathComponent(id).path)
        let workers = processesRecorded(in: pids)
        defer { stopSurvivors(workers) }

        let answer = try #require(refused[3])
        #expect(answer.isError)
        #expect(answer.text.contains("fault"),
                "cowork failed at its own job, which is not the caller's mistake")
        #expect(answer.text.contains("the cancellation could not be recorded"))
        #expect(workers.contains { stillRunning($0) },
                """
                a worker stopped on an ending nobody can read back is the same untruth inverted: \
                the caller would go on reading `running` for work that is already dead
                """)
        #expect(storedRecord(id, under: records)?["state"] as? String == "running",
                "and the record still says what is actually true")
    }
}
