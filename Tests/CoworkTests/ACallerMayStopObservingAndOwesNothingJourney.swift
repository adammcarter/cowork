//: @use-case:dispatch.next_call.a_caller_may_stop_observing_and_owes_nothing
import Foundation
import Testing

/// The journey for `dispatch.next_call.a_caller_may_stop_observing_and_owes_nothing`.
///
/// **Round one, finding 3, and the words "DO THIS NEXT" are what it killed.** v1
/// said the line is a directive, not a hint, and then said it is never an
/// obligation. Both cannot be the contract, and under the mandatory reading the
/// feature converts an asynchronous API into a serial one:
///
/// ```
///   dispatch A  →  next: wait A  →  the agent obeys, and BLOCKS
///                                   job B is never dispatched
/// ```
///
/// Fan-out destroyed by a helpful line. v2 scoped the directive to its dispatch
/// and thought that fixed it; round two, finding 6 found the obligation had been
/// quietly restored one sentence over — "the caller owes each dispatch a call
/// eventually" makes deliberately abandoning one into disobedience.
///
/// So the condition is stated rather than implied: **the directive is
/// authoritative if the caller chooses to go on observing this dispatch.** It
/// answers what advances what I know about THIS dispatch; it never says "before
/// anything else", and it never says "you must keep watching". Abandoning one is
/// a decision cowork has no standing to overrule.
///
/// The modality itself is prose and no test can read it. What these arms pin is
/// everything downstream of it: doing something else works, doing nothing works,
/// and neither costs the caller anything.
@Suite
struct ACallerMayStopObservingAndOwesNothingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a caller told to wait may fan out instead, and both dispatches keep going`()
        throws
    {
        #expect(canaryIsAbsent)
        // Finding 3's repro exactly. The second dispatch is made WITHOUT obeying
        // the first directive, and both must be live afterwards — a build whose
        // directive had become a precondition would have serialised them.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let started = Date()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("job A"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("job B"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "dispatch_status", ["id": minted(replies, at: 3)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let elapsed = Date().timeIntervalSince(started)
        let jobA = try #require(replies[2]).text
        let liveA = try #require(replies[4]).text
        let liveB = try #require(replies[5]).text

        #expect(directs(jobA), "job A really was directed to wait. \(jobA)")
        #expect(elapsed < 10, """
        and dispatching B did not wait A out — the directive is not a \
        precondition, and a build that made it one would have turned an \
        asynchronous API into a serial one. \(elapsed)s
        """)
        #expect(NextCall.liveStates.contains(fact("state", in: liveA) ?? "")
                && NextCall.liveStates.contains(fact("state", in: liveB) ?? ""),
                "both are genuinely in flight together. \(liveA)\n\(liveB)")
        #expect(canaryIsAbsent)
    }

    @Test func `a caller told to wait may cancel instead, and the cancellation is ordinary`()
        throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("I may change my mind"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        let told = try #require(replies[2]).text
        let stopping = try #require(replies[3])
        let after = try #require(replies[4]).text
        let survivors = processesRecorded(in: pids)
        defer { stopSurvivors(survivors) }

        #expect(directs(told), "the caller really was told what advances it. \(told)")
        #expect(!stopping.isError, """
        and doing something else is not refused, deprecated or warned about. \
        \(stopping.text)
        """)
        #expect(fact("state", in: after) == "cancelled",
                "the cancellation is cowork's ordinary ending, unchanged. \(after)")
        #expect(!survivors.isEmpty,
                "a worker really was there to stop — otherwise `allGone` is vacuously true")
        #expect(allGone(survivors),
                "and it really stopped, which is what makes it a genuine alternative")
        #expect(canaryIsAbsent)
    }

    @Test func `a caller told to wait may do nothing, and the work reaches its own ending`()
        throws
    {
        #expect(canaryIsAbsent)
        // Walking away costs nothing, and the directive has not expired for a
        // caller who comes back. A directive offered only once would make
        // observing an obligation by another route: miss it and the silence you
        // are left with is the one that means finished.
        let environment = try stage.configured(stage.backend(
            "unhurried", running: try stage.script("unhurried", """
            sleep 3
            printf '%s\\n' '\(nextCallPayload("finished regardless"))'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("I will not wait"), "backend": "unhurried",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 40]) },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let once = try #require(replies[3]).text
        let again = try #require(replies[4]).text
        let settled = try #require(replies[5]).text

        #expect(directive(in: once) == NextCall.waiting(on: id), "\(once)")
        #expect(directive(in: again) == NextCall.waiting(on: id), """
        Asked twice, told twice. A directive that appeared only on first reading \
        would leave the second reader with a silence that means something else \
        entirely. \(again)
        """)
        #expect(fact("state", in: settled) == "succeeded",
                "the work carried on regardless of which call was made. \(settled)")
        #expect(spokenOnStdout(settled).contains(nextCallPayload("finished regardless")),
                "\(settled)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.a_caller_may_stop_observing_and_owes_nothing
