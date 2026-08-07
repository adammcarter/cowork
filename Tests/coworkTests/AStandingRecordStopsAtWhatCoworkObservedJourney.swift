//: @use-case:dispatch.standing.the_record_says_what_cowork_did_and_never_what_the_worker_read
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.the_record_says_what_cowork_did_and_never_what_the_worker_read`.
///
/// **Round 1 finding 3 caught the design contradicting itself**: it admitted in
/// one section that cowork can never watch an agent load the file, then claimed
/// in another that the record shows what the worker "actually received". Only
/// one of those can be true, and it is the first.
///
/// ```
///   standing.requested        the caller supplied prose, and its bytes
///   standing.written          cowork created the carrier at a path it owns
///   standing.offered=argv     the path was put in the argv it launched
///   standing.load=unverified  ALWAYS, for the CLI carrier
/// ```
///
/// `delivered` and `received` are reserved for a proof cowork holds, and it
/// holds none for a CLI worker. The sharpest arm here is the one where the
/// worker demonstrably DID read the file — the record still says `unverified`,
/// because cowork did not see it happen and a build that upgraded the word on
/// this evidence would be inferring rather than observing.
///
/// `standing.offered=argv` is also cross-checked against the worker's OWN
/// arguments rather than merely believed. Round 4's gap was precisely a build
/// that derives that claim from the presence of a config key.
@Suite
struct AStandingRecordStopsAtWhatCoworkObservedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configured() throws -> [String: String] {
        try stage.configured(
            stage.standingBackend("rules", running: try stage.standingWorker("quiet")))
    }

    /// Every line of a status that is about standing instructions.
    ///
    /// Scoped rather than searched over the whole rendering: a status carries
    /// the task, the transcript and the verdict's own diagnostics, and a
    /// forbidden word found anywhere in all of that would be a journey failing
    /// on somebody else's line.
    private func standingFacts(in status: String) -> [String] {
        status.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { $0.contains("standing.") }
    }

    @Test func `records the stages it observed, and stops there`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())
        let witness = stage.witness("quiet")

        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(witness.ran, "no worker ran: \(witness.summary)")

        for observed in ["standing.requested", "standing.written", "standing.offered=argv",
                         "standing.load=unverified"] {
            #expect(outcome.status.contains(observed), """
                the record does not carry `\(observed)`, so a later reader cannot tell what \
                cowork actually did: \(outcome.status)
                """)
        }

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `says how many bytes the caller supplied, beside the fact that they did`() throws {
        // The design does not say `standing.requested` on its own: it says "the
        // caller supplied prose, AND ITS BYTES". The count is what lets a later
        // reader tell rules that were in force apart from a caller whose prose
        // was quietly dropped on the way — and it is the one number the two size
        // refusals next door are decided on.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())
        let counted = "\(conspicuousProse.utf8.count)"

        let requested = standingFacts(in: outcome.status).filter {
            $0.contains("standing.requested")
        }
        #expect(!requested.isEmpty,
                "the record does not say the caller supplied prose at all: \(outcome.status)")
        #expect(requested.contains { $0.contains(counted) }, """
            `standing.requested` is recorded without the size of what was requested. \
            \(counted) bytes were supplied; the record says: \(requested)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `says load is unverified even when the worker demonstrably read the file`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())
        let witness = stage.witness("quiet")

        // The worker really did open it — the bytes are on this stage. Cowork
        // still did not SEE that, and a record that said otherwise would be
        // reporting an inference as an observation.
        #expect(witness.prose == Data(conspicuousProse.utf8), """
            the fixture proves nothing unless the worker actually read the carrier: \
            \(witness.summary)
            """)
        #expect(outcome.status.contains("standing.load=unverified"), "\(outcome.status)")

        let facts = standingFacts(in: outcome.status)
        #expect(!facts.isEmpty, "no standing facts were recorded at all: \(outcome.status)")
        // Exactly the two words the design RESERVES for a proof cowork holds.
        // Nothing wider: an honest line may well use ordinary English about
        // reading a file, and a journey that failed on that would be policing
        // prose rather than the claim.
        for word in ["delivered", "received"] {
            #expect(!facts.contains(where: { usesTheWord(word, in: $0) }), """
                a standing fact claims the worker `\(word)` the prose, which is a proof cowork \
                does not hold: \(facts)
                """)
        }

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `names the same path in the record that the worker was launched with`() throws {
        // Round 4's gap, closed from the outside: `standing.offered=argv` has to
        // be derived from the argv cowork actually launched, and the only thing
        // that can settle that is the worker's own arguments.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())
        let witness = stage.witness("quiet")

        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(!witness.carrier.isEmpty, "the worker was handed no path: \(witness.summary)")
        #expect(outcome.status.contains(witness.carrier), """
            the record names no path the worker was actually given. It was launched with \
            `\(witness.carrier)`; the record says: \(standingFacts(in: outcome.status))
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `retains the prose with the dispatch, so a later reader can see the rules`() throws {
        // ADR 025 clause 10. The worker here prints nothing but a fixed line, so
        // the prose can only reach a status by having been retained — a build
        // that merely echoed the transcript back would show nothing.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(outcome.status.contains(standingSentinel), """
            the prose the caller put in front of this worker is nowhere in its record, so \
            nobody reading it later can see what constraints the work was done under: \
            \(outcome.status)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.the_record_says_what_cowork_did_and_never_what_the_worker_read
