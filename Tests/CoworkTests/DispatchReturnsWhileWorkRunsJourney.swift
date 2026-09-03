import Foundation
import Testing

/// The journey for `dispatch.start.identifier_returns_while_the_work_runs_elsewhere`.
///
/// The row claims the call answers with an identifier while the work carries on
/// somewhere else. The word doing the work is ELSEWHERE: a dispatch that ran
/// the task inline and returned an identifier afterwards would satisfy every
/// description of the reply and none of the promise, and a caller would
/// discover it only as a handler that never came back.
///
/// So this measures the call against a worker that demonstrably outlasts it,
/// and asks cowork what it thinks of that dispatch while it is still going.
/// A stub cannot be told from the real thing here — it returns instantly
/// either way — which is why the subject has to be a real process.
@Suite
struct DispatchReturnsWhileWorkRunsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `the call answers long before the worker does, and the worker is still going`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("slow", running: try stage.script("slow", "sleep 5\nprintf 'at last'")))

        let clock = Clocked()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in clock.started = Date(); return .call(id: 2, "dispatch_start",
                                                        ["intent": "a journey dispatch", "task": "take your time", "backend": "slow",
                                                         "workspace": NSNull()]) },
            { replies in
                clock.answered = Date()
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(replies[2])
        #expect(id.hasPrefix("d_"), "cowork minted it; the caller never supplied one")
        #expect(!id.contains("slow") && !id.contains("take"),
                "and nothing about the task can be read back out of it")

        let elapsed = clock.answered.timeIntervalSince(clock.started)
        #expect(elapsed < 2, "the call did not wait out a five-second worker: \(elapsed)s")

        let live = try #require(replies[3]).text
        #expect(live.contains("state: running") || live.contains("state: launching"),
                "the work is genuinely elsewhere and has not finished")
        #expect(live.contains("containment: pending"),
                "nobody has finished with it, so the question is open rather than closed unasked")
    }

    @Test func `several dispatches in flight together keep separate identifiers and separate endings`()
        throws
    {
        // Sequential calls into a server that is already holding live workers.
        // The first was the one that could not be made at all while `dispatch`
        // blocked for a worker's whole life.
        let environment = try stage.configured(
            stage.backend("counter", running: try stage.script("counter", "sleep 1\nprintf '%s' \"$1\"")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "one", "backend": "counter", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "two", "backend": "counter", "workspace": NSNull()]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "three", "backend": "counter", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_wait",
                               ["id": identifier(replies[3]), "timeout_seconds": 20]) },
            { replies in .call(id: 7, "dispatch_wait",
                               ["id": identifier(replies[4]), "timeout_seconds": 20]) },
        ], environment: environment)

        let identifiers = [2, 3, 4].map { identifier(replies[$0]) }
        #expect(Set(identifiers).count == 3, "no two dispatches share an identifier")

        // Each worker echoes its own task, so a shared identifier or a crossed
        // record would show up as an answer landing on the wrong dispatch.
        for (reply, task) in zip([5, 6, 7], ["one", "two", "three"]) {
            let status = try #require(replies[reply]).text
            #expect(status.contains("state: succeeded"))
            #expect(spokenOnStdout(status) == task, "\(task) came back on its own dispatch")
        }
    }
}

/// When the call was made and when it answered. A class because the steps that
/// record it are closures the conversation calls, and a struct copy would take
/// the timings with it.
private final class Clocked: @unchecked Sendable {
    var started = Date()
    var answered = Date()
}
