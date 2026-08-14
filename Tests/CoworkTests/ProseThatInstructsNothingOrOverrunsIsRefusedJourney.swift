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
///   whitespace   the same refusal. Trim is the whole rule: spaces, tabs and
///                newlines instruct nothing, and `isEmpty` alone would admit
///                them and hand the worker a file of spaces on every turn.
///   over 64 KiB  refused, never trimmed — ADR 025 clause 2 forbids partial
///                delivery, and a truncated RULE is worse than an absent one:
///                "never delete without asking" cut in half is an instruction
///                to delete.
///   exactly      delivered. A bound refuses what is over it and nothing else;
///   64 KiB       an off-by-one here silently denies the largest legal payload.
/// ```
///
/// Every arm also asserts that NOTHING WAS DISCLOSED. A refusal that happens
/// after the spawn is not a refusal: for a backend that carries its task in argv
/// the spawn IS the disclosure, and nothing later takes it back. The same
/// sentence with one word changed is what the endpoint arms assert — there the
/// REQUEST is the disclosure, and a stub that recorded nothing is what settles
/// it.
///
/// **Both refusals are asked of a MODEL as well as of a worker**, because
/// neither is about a file, a flag or a carrier. They are facts about the prose
/// itself, and a build that checked them on the CLI path alone would pass every
/// CLI arm here while putting 65537 bytes on the wire.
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

    /// The same two refusals, aimed at a MODEL rather than at a worker.
    ///
    /// Neither rule is about a file, a flag or a carrier: `standing.empty` and
    /// `standing.too-large` are facts about the prose itself, and the design
    /// says they apply to a model dispatch identically. A build that checked
    /// them on the CLI path only would put a caller's 65537 bytes on the wire,
    /// or ask a model to obey an empty rule, and pass every arm above.
    private func withAModelAt(_ port: Int) throws -> [String: String] {
        try stage.endpointConfigured(port: port)
    }

    @Test func `refuses prose that instructs nothing, before any worker starts`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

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

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses standing prose made only of whitespace, before any worker starts`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: "   \n\t  ",
                                           in: try configured("never-whitespace"))

        #expect(outcome.wasRefused, """
            whitespace-only standing prose was accepted, so a worker is being handed a file of \
            spaces and a caller believes rules are in force: \(outcome.status)
            """)
        #expect(outcome.refusal.contains("standing.empty"), """
            the refusal does not name WHICH rule turned it down, so a caller cannot branch on \
            it without reading English: \(outcome.refusal)
            """)
        let witness = stage.witness("never-whitespace")
        #expect(!witness.ran, "a worker was started for a dispatch that was refused")
        #expect(witness.prose == nil,
                "and nothing was written for it either: \(witness.summary)")

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses prose one byte over the ceiling, rather than trimming it`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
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

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `delivers prose of exactly the ceiling, whole`() throws {
        // The arm that stops the refusal above being satisfied by a build that
        // refuses everything large. A bound refuses what is OVER it.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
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

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses prose that instructs nothing before it contacts a model`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let stub = try StubEndpoint(stage, named: "never-empty-model",
                                    replying: completionResponse(saying: "understood"))
        try stub.start()
        defer { stub.stop() }

        let outcome = try standingDispatch("work", to: "omlx/qwen", prose: "",
                                           in: try withAModelAt(stub.port))

        #expect(outcome.wasRefused, """
            empty standing prose was accepted for a model dispatch, so a caller believes rules \
            are in force and the request carries an instruction that instructs nothing: \
            \(outcome.status)
            """)
        #expect(outcome.refusal.contains("standing.empty"), """
            the refusal does not name WHICH rule turned it down, and it is the same rule by the \
            same name whether the prose was going to a worker or to a model: \(outcome.refusal)
            """)
        #expect(stub.received.isEmpty, """
            the refusal came after cowork had already contacted the host — for an endpoint the \
            REQUEST is the disclosure, exactly as the spawn is for an argv worker: \
            \(stub.received.prefix(400))
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses prose over the ceiling before it contacts a model`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let tooMuch = proseOfExactly(standingCeilingBytes + 1)
        let stub = try StubEndpoint(stage, named: "never-oversized-model",
                                    replying: completionResponse(saying: "understood"))
        try stub.start()
        defer { stub.stop() }

        let outcome = try standingDispatch("work", to: "omlx/qwen", prose: tooMuch,
                                           in: try withAModelAt(stub.port))

        #expect(outcome.wasRefused, """
            \(tooMuch.utf8.count) bytes of standing prose was accepted for a model dispatch \
            against a \(standingCeilingBytes)-byte ceiling: \(outcome.status)
            """)
        #expect(outcome.refusal.contains("standing.too-large"),
                "the refusal does not name the rule: \(outcome.refusal)")
        #expect(stub.received.isEmpty, """
            and the oversized prose was put on the wire before anything refused it: \
            \(stub.received.prefix(400))
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.empty_or_oversized_prose_is_refused_before_any_worker_starts
