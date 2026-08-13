import Foundation
import Testing

/// The journey for `dispatch.observe.a_caller_can_wait_for_an_ending_and_giving_up_stops_nothing`.
///
/// The row claims two things that pull against each other. A caller can hold
/// until the dispatch is FINISHED WITH — the ending and the worker's own words
/// both, so what comes back does not quietly change afterwards — and the limit
/// on that hold bounds the CALL and never the work, so a caller who gives up
/// has stopped nothing.
///
/// Both need a real worker. The first is about a window between an ending being
/// decided and its transcript draining, which only exists when there is a pipe;
/// the second is only meaningful if something is still running to be stopped.
///
/// Two of the row's outcomes are NOT proven here, and deliberately: several
/// callers waiting on one dispatch with different limits, and a dispatch that
/// settles in the instant between the record being read and the wait being
/// registered. Both need two calls in flight at once against one session, and
/// the client this journey uses sends the next call only when the last has been
/// answered. They are left for a harness that can hold two calls open.
@Suite
struct WaitingForAnEndingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a wait returns the ending and what the worker said, together`() throws {
        let environment = try stage.configured(
            stage.backend("thinker", running: try stage.script("thinker", """
            sleep 1
            printf 'the considered answer'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "think about it", "backend": "thinker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let settled = try #require(replies[3]).text
        #expect(settled.contains("state: succeeded"))
        #expect(settled.contains("output: complete"),
                "finished WITH, not merely finished — the transcript has drained too")
        #expect(spokenOnStdout(settled) == "the considered answer",
                "so a caller has no reason to read it again a moment later")
    }

    @Test func `a limit that runs out answers with the dispatch as it is, and stops nothing`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("unhurried", running: try stage.script("unhurried", """
            sleep 4
            printf 'finished in my own time'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "no rush", "backend": "unhurried", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 1]) },
            { replies in .call(id: 4, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let gaveUp = try #require(replies[3])
        let expired = gaveUp.text
        #expect(!gaveUp.isError, "giving up on the wait is not an error")
        #expect(expired.contains("state: running") || expired.contains("state: launching"),
                "the dispatch exactly as it is, never an invented ending")
        #expect(!expired.contains("cancelled"), "the limit bounds the call and not the work")

        // The proof that the abandonment cost nothing: the same dispatch,
        // asked again, reaches the ending it was always going to reach.
        let eventual = try #require(replies[4]).text
        #expect(eventual.contains("state: succeeded"))
        #expect(spokenOnStdout(eventual) == "finished in my own time")
    }

    @Test func `waiting on an identifier nobody issued is refused rather than waited out`() throws {
        let environment = try stage.configured(
            stage.backend("any", running: try stage.script("any", "printf 'done'")))

        // The limit is deliberately far larger than the budget below. The claim
        // is that the limit was never entered at all, and the margin is what
        // makes that claim survive a busy machine: the elapsed time here also
        // contains a process launch and a handshake, so a budget close to the
        // limit would be measuring the machine rather than cowork. Ten times is
        // an answer; three times was a coin toss, and it came up tails.
        let started = Date()
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "wait",
                                     ["id": "d_nobody-issued-this", "timeout_seconds": 300])],
                              environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("no such dispatch: d_nobody-issued-this"))
        #expect(Date().timeIntervalSince(started) < 30,
                "refused at once, rather than held for a limit against nothing")
    }

    @Test func `a limit spelt as a key wait does not declare is refused, never dropped`() throws {
        // `seconds` is the spelling a caller reaches for; cowork reads
        // `timeout_seconds`. Accepting the call and quietly applying the
        // standing limit instead is the silent degradation ADR 016 clause 4
        // forbids, and it is the worst shape of it: the answer is well formed,
        // so the caller is told their limit was honoured when it was dropped.
        // An agent caller cannot tell "honoured" from "ignored" from the reply,
        // which is why the refusal has to come from the tool rather than from a
        // reader noticing later.
        let environment = try stage.configured(
            stage.backend("prompt", running: try stage.script("prompt", "printf 'at once'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "no rush", "backend": "prompt", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "seconds": 1]) },
        ], environment: environment)

        let refused = try #require(replies[3])
        #expect(refused.isError,
                "an undeclared limit was accepted and silently dropped: \(refused.text)")
        #expect(refused.text.hasPrefix("refused"),
                "an undeclared key is a refusal, never a fault: \(refused.text)")
        #expect(refused.text.contains("`seconds` is not an argument it declares"),
                "the refusal did not name the key the caller got wrong: \(refused.text)")
        #expect(refused.text.contains("timeout_seconds"),
                "and it did not say the spelling that would have worked: \(refused.text)")
    }
}
