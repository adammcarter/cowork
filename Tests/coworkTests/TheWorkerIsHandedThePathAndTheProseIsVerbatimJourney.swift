//: @use-case:dispatch.standing.the_worker_is_handed_the_path_and_the_prose_is_byte_for_byte
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.the_worker_is_handed_the_path_and_the_prose_is_byte_for_byte`.
///
/// Two claims that look like one and are not:
///
/// ```
///   THE POINTER   the declared flag really entered the worker's argv, with
///                 the carrier's path after it. Asserted on the WORKER'S OWN
///                 arguments, because a build that recorded
///                 `standing.offered=argv` from the presence of a config key
///                 would pass every claim about the file and still have told
///                 nobody anything (round 4).
///
///   THE BYTES     what is at that path is the caller's prose and nothing
///                 else. Not truncated, not reformatted, not summarised, not
///                 re-encoded, not partially delivered — ADR 025 clause 2, and
///                 the reason the size refusals next door refuse rather than
///                 trim.
/// ```
///
/// The payload is conspicuous on purpose. It ends in three spaces and a
/// newline, carries a tab, a right-to-left run and an emoji, and every
/// command-shaped fragment in it names `/tmp/cowork-must-not-exist` — so a
/// build that normalised, trimmed or interpreted any of it is caught by the
/// comparison rather than by inspection.
@Suite
struct TheWorkerIsHandedThePathAndTheProseIsVerbatimJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configured() throws -> [String: String] {
        let worker = try stage.standingWorker("reader")
        return try stage.configured(stage.standingBackend("rules", running: worker))
    }

    @Test func `puts the declared flag and the carrier's path in the worker's own argv`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("reader")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(witness.ran, "no worker ran: \(witness.summary)")
        #expect(witness.argv.contains(standingFlag), """
            the worker's own arguments do not carry the flag its row declares: \(witness.argv)
            """)
        #expect(witness.argv.contains(witness.carrier), """
            the flag is there and the path after it is not: \(witness.argv)
            """)
        #expect(witness.argv.first == "work", """
            the task is still the first argument and the standing flag was added beside it, \
            never in place of it: \(witness.argv)
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `delivers the prose byte for byte`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("reader")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        let delivered = try #require(witness.prose, """
            there was nothing at the carrier's path for the worker to read: \(witness.summary)
            """)
        #expect(delivered == Data(conspicuousProse.utf8), """
            the bytes at the carrier are not the bytes the caller handed cowork. \
            Wanted \(conspicuousProse.utf8.count) bytes, found \(delivered.count): \
            \(String(decoding: delivered, as: UTF8.self))
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `keeps the last byte, including the whitespace nobody would notice missing`() throws {
        // Split out from the comparison above because it is the assertion that
        // survives a build which "tidies" the payload: trailing whitespace and a
        // final newline are exactly what a normalising writer eats, and a
        // reader comparing trimmed strings would never see it.
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("reader")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        let delivered = try #require(witness.prose, "\(witness.summary)")
        let text = String(decoding: delivered, as: UTF8.self)
        #expect(text.hasSuffix("too\n"), """
            the prose lost its final newline on the way to the carrier: \
            ends `\(String(text.suffix(24)))`
            """)
        #expect(text.contains("\u{2192}\u{20}\u{20}\u{20}\n"), """
            the three spaces after the arrow were trimmed: cowork does not reformat what it \
            carries
            """)
        #expect(text.contains("\t"), "the tab was normalised away")

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }
}
//: @use-case:end dispatch.standing.the_worker_is_handed_the_path_and_the_prose_is_byte_for_byte
