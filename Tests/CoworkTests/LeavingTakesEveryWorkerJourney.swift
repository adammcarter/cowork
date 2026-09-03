import Foundation
import Testing

/// The journey for `dispatch.lifecycle.cowork_leaving_takes_every_worker_with_it`.
///
/// The row claims cowork's departure is a lifecycle event and not a disappearance:
/// every dispatch it is holding ends `cancelled` with a diagnostic saying it was
/// a SHUTDOWN rather than somebody's request, nothing it started is still
/// running afterwards, and it leaves with a clean exit status rather than
/// abandoning the question.
///
/// This is the one behaviour that cannot be reached through a tool call at all.
/// It begins when the client closes the pipe and it is over before anything
/// could be asked about it — so the journey ends the session the way a real
/// client ends one, waits for the process to go, and reads the records
/// afterwards with a second cowork. A test that terminated the server instead
/// would run none of the departure, which was exactly the bug: the drain
/// walked past a live dispatch and cowork exited announcing a clean drain with
/// its worker still going.
///
/// Two of the row's outcomes are NOT proven here. A dispatch offered AFTER the
/// departure has begun cannot be offered at all once the pipe is closed, and a
/// dispatch caught precisely between authorisation and hand-over needs the
/// window forced open from inside. Both are pinned below the transport, where
/// the window can be held.
@Suite
struct LeavingTakesEveryWorkerJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `closing the session ends every worker cowork was holding, and says it was a shutdown`()
        throws
    {
        let first = stage.path("first-pids")
        let second = stage.path("second-pids")
        let environment = try stage.configured(
            stage.backend("one", running: try stage.script("one", worker(recording: first)))
            + stage.backend("two", running: try stage.script("two", worker(recording: second))))

        // More than one, because claiming one ending and waiting on it before
        // claiming the next let a short-lived worker settle in between — and
        // which dispatches the departure accounted for then came down to
        // dictionary order.
        let departure = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "long job one", "backend": "one", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "long job two", "backend": "two", "workspace": NSNull()]) },
            { replies in
                // Both workers must genuinely exist before the pipe closes.
                // Closing first would prove that cowork can leave, not that it
                // takes its workers with it.
                _ = processesRecorded(in: first)
                _ = processesRecorded(in: second)
                return .call(id: 4, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        #expect(try #require(departure.replies[4]).text.contains("state: running"),
                "there was live work to take, which is what makes the rest mean anything")
        #expect(departure.exitStatus == 0,
                "it left on its own and said the departure went cleanly")

        let workers = processesRecorded(in: first) + processesRecorded(in: second)
        #expect(workers.count == 4, "two workers and the child each of them started")
        #expect(allGone(workers), "nothing cowork started is still running once it has gone")

        // Read by a second cowork, because the first is gone — which is the
        // point of writing the records down at all.
        let identifiers = [2, 3].map { identifier(departure.replies[$0]) }
        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": identifiers[0]]),
                            .call(id: 3, "dispatch_status", ["id": identifiers[1]])],
                           environment: environment)

        for reply in [2, 3] {
            let status = try #require(read[reply]).text
            #expect(status.contains("state: cancelled"),
                    "no worker failed here; cowork ended them on its way out")
            #expect(status.contains("diagnostic: cancelled.shutdown"),
                    "a departure, not somebody's request and not a ceiling")
        }
    }

    /// A worker with a child of its own that would run for five minutes. The
    /// child is what makes "nothing is still running" worth asserting.
    private func worker(recording pids: String) -> String {
        """
        printf '%s\\n' "$$" > '\(pids)'
        sleep 300 &
        printf '%s\\n' "$!" >> '\(pids)'
        wait
        """
    }
}
