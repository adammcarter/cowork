//: @use-case:dispatch.standing.empty_or_oversized_prose_is_refused_before_any_worker_starts
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.empty_or_oversized_prose_is_refused_before_any_worker_starts`.
///
/// Both refusals are the same rule seen from two ends: cowork does not
/// partially deliver standing prose, so there is no shorter thing to hand a
/// worker when the prose is wrong.
///
/// ```
///   empty        an instruction that instructs nothing. There is no worker
///                for whom writing an empty file is the requested outcome.
///   over 64 KiB  refused, never trimmed — ADR 025 clause 2 forbids partial
///                delivery, and a truncated RULE is worse than an absent one:
///                "never delete without asking" cut in half is an instruction
///                to delete.
///   exactly      delivered. A bound refuses what is over it and nothing else;
///   64 KiB       an off-by-one here silently denies the largest legal payload.
/// ```
///
/// Every arm also asserts that NO WORKER RAN. A refusal that happens after the
/// spawn is not a refusal: for a backend that carries its task in argv the
/// spawn IS the disclosure, and nothing later takes it back.
@Suite
struct ProseThatInstructsNothingOrOverrunsIsRefusedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configured(_ worker: String) throws -> [String: String] {
        try stage.configured(stage.standingBackend("rules",
                                                   running: try stage.standingWorker(worker)))
    }

    @Test func `refuses prose that instructs nothing, before any worker starts`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "rules", prose: "",
                                           in: try configured("never-empty"))

        #expect(outcome.wasRefused, """
            empty standing prose was accepted, so a worker is being handed a file with nothing \
            in it and a caller believes rules are in force: \(outcome.status)
            """)
        #expect(outcome.refusal.contains("standing.empty"), """
            the refusal does not name WHICH rule turned it down, so a caller cannot branch on \
            it without reading English: \(outcome.refusal)
            """)
        #expect(!stage.witness("never-empty").ran,
                "a worker was started for a dispatch that was refused")

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `refuses prose one byte over the ceiling, rather than trimming it`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let tooMuch = proseOfExactly(standingCeilingBytes + 1)

        let outcome = try standingDispatch("work", to: "rules", prose: tooMuch,
                                           in: try configured("never-oversized"))

        #expect(outcome.wasRefused, """
            \(tooMuch.utf8.count) bytes of standing prose was accepted against a \
            \(standingCeilingBytes)-byte ceiling: \(outcome.status)
            """)
        #expect(outcome.refusal.contains("standing.too-large"),
                "the refusal does not name the rule: \(outcome.refusal)")
        #expect(outcome.refusal.contains("\(standingCeilingBytes)"), """
            and it does not say what the ceiling actually is, so the caller cannot know what \
            would fit: \(outcome.refusal)
            """)

        let witness = stage.witness("never-oversized")
        #expect(!witness.ran, "a worker was started for a dispatch that was refused")
        #expect(witness.prose == nil,
                "and nothing was written for it either: \(witness.summary)")

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `delivers prose of exactly the ceiling, whole`() throws {
        // The arm that stops the refusal above being satisfied by a build that
        // refuses everything large. A bound refuses what is OVER it.
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let exactly = proseOfExactly(standingCeilingBytes)

        let outcome = try standingDispatch("work", to: "rules", prose: exactly,
                                           in: try configured("at-the-ceiling"))

        #expect(!outcome.wasRefused, """
            exactly \(standingCeilingBytes) bytes is inside the ceiling and was refused: \
            \(outcome.refusal)
            """)
        let witness = stage.witness("at-the-ceiling")
        #expect(witness.prose?.count == standingCeilingBytes, """
            the largest legal payload did not arrive whole: \(witness.summary)
            """)
        #expect(witness.prose == Data(exactly.utf8), "and it is not the same bytes either")

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }
}
//: @use-case:end dispatch.standing.empty_or_oversized_prose_is_refused_before_any_worker_starts
