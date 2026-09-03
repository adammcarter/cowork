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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "think about it", "backend": "thinker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let settled = try #require(replies[3]).text
        #expect(settled.contains("state: succeeded"))
        #expect(settled.contains("output: complete"),
                "finished WITH, not merely finished — the transcript has drained too")
        #expect(spokenOnStdout(settled) == "the considered answer",
                "so a caller has no reason to read it again a moment later")
    }

    @Test func `a wait that meets an ending whose evidence has not arrived holds for the evidence`()
        throws
    {
        // The arm the test above cannot reach. Every other wait here is issued
        // while the worker is still going, so the record it meets is live and
        // the only way back is the settlement that releases it. This one is
        // issued INSIDE the window where the ending has already won and the
        // evidence has not been written — terminal on disk with `settlement:
        // pending` — which is the only shape `wait` can get wrong by answering
        // at the ending rather than at the end of the evidence.
        //
        // The window is the product's own, not a fixture's. Cowork commits an
        // ending BEFORE it signals anything, and only then stops the worker,
        // waits out the grace it owes it, and drains what it said. A worker
        // that ignores SIGTERM spends that grace in full instead of collapsing
        // it the moment it is asked to stop, which is what makes the window
        // wide enough to knock on.
        //
        // What a caller loses if `wait` answers early: `output: pending`, no
        // transcript, and an answer that materially changes a moment later —
        // the exact thing "finished WITH" exists to prevent.
        #expect(canaryIsAbsent)
        let stubborn = try stage.script("stubborn", """
        trap '' TERM
        printf 'got this far before the ceiling'
        n=0
        while [ "$n" -lt 300 ]; do
          n=$((n + 1))
          sleep 0.1
        done
        """)
        let environment = try stage.configured(
            stage.backend("stubborn", running: stubborn, ceilingSeconds: 1))
        let records = URL(fileURLWithPath: stage.path("dispatches"))
        let window = SightedWindow()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "refuse to be asked nicely", "backend": "stubborn",
                          "workspace": NSNull()]) },
            { replies in
                // Knock only once the ending is committed and the evidence is
                // still outstanding. Sighted from the store, which is the only
                // place this window is visible from — a caller cannot ask about
                // a state whose whole nature is that it is about to change.
                window.wasSighted = terminalWithEvidenceOutstanding(
                    identifier(replies[2]), under: records)
                return .call(id: 3, "dispatch_wait",
                             ["id": identifier(replies[2]), "timeout_seconds": 30])
            },
            { replies in .call(id: 4, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)

        // Asserted rather than assumed. A run that never reached the window
        // proves nothing about what `wait` does inside it, and would otherwise
        // pass in silence.
        #expect(window.wasSighted, """
        the record was never seen terminal with its evidence still outstanding, so this arm \
        never reached the window it is about
        """)

        let settled = try #require(replies[3]).text
        #expect(settled.contains("state: timed_out"),
                "the ending itself is reported, and by the word cowork stopped it under")
        #expect(settled.contains("output: complete"), """
        the wait answered at the ending rather than at the end of the evidence: a caller \
        collecting a result is handed a settlement that is still pending, on a record that \
        materially changes a moment later: \(settled)
        """)
        #expect(spokenOnStdout(settled).contains("got this far before the ceiling"), """
        the ending came back without the worker's own words, which is half an answer handed \
        over as a whole one: \(settled)
        """)

        // And the proof that it did not change afterwards, which is the claim
        // the row actually makes: the same read a moment later says the same
        // thing. Paired with the transcript above being non-empty, so two
        // silences cannot agree with each other.
        let later = try #require(replies[4]).text
        #expect(!spokenOnStdout(settled).isEmpty)
        #expect(spokenOnStdout(later) == spokenOnStdout(settled), """
        what the wait handed back is not what the dispatch says a moment later, so the caller \
        was answered before there was an answer: \(later)
        """)
        #expect(canaryIsAbsent)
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "no rush", "backend": "unhurried", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 1]) },
            { replies in .call(id: 4, "dispatch_wait",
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
                               .call(id: 2, "dispatch_wait",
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "no rush", "backend": "prompt", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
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

// MARK: The window between an ending and its evidence

/// Whether the window this journey needs was actually reached. A class because
/// it is written inside a conversation step and read after it.
private final class SightedWindow: @unchecked Sendable {
    var wasSighted = false
}

/// Hold until this dispatch's record is between its ending and its evidence:
/// terminal, with the settlement still outstanding.
///
/// Read from the STORE, which is the only surface this window is visible on. A
/// caller cannot be asked about it, because every caller-facing answer about it
/// is the thing under test.
///
/// It gives up the moment the settlement lands rather than looping to the
/// deadline, so a run that arrived too late reports that it missed the window
/// instead of looking exactly like one that never had a window at all.
private func terminalWithEvidenceOutstanding(_ id: String, under records: URL,
                                             within seconds: TimeInterval = 30) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let stored = storedRecord(id, under: records),
           let state = stored["state"] as? String,
           let settlement = stored["settlement"] as? String {
            if settlement != "pending" { return false }
            if state == "timed_out" { return true }
        }
        // Tight, because the window is the grace a stopped worker is owed and
        // is measured in whole seconds only at its widest. A sleep long enough
        // to be polite is long enough to miss it.
        usleep(200)
    }
    return false
}
