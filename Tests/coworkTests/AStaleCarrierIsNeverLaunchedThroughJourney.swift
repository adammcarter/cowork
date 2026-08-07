//: @use-case:dispatch.standing.a_carrier_that_outlives_its_dispatch_is_reconciled_and_never_launched_through
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.a_carrier_that_outlives_its_dispatch_is_reconciled_and_never_launched_through`.
///
/// **Round 1 finding 4.** "Removed when the dispatch settles" has no crash and
/// no failed-cleanup story, and the residue is worse than ordinary litter: an
/// agent whose seeded configuration reads a fixed path would silently inherit a
/// dead dispatch's rules as its own. So the claim is durable, reconciled at
/// startup, and a stale carrier is never launched through — and cleanup is
/// recorded as an OBSERVED OUTCOME rather than assumed.
///
/// **How the orphan is staged, and why not by killing cowork.** A SIGKILL from
/// outside is what produces one in the wild, but a journey that kills a station
/// mid-dispatch is racing the very window it wants to be inside. The file's own
/// immutable flag produces the identical end state deterministically: cowork's
/// unlink fails, the carrier survives WITH THE IDENTITY COWORK CREATED, and the
/// next station meets exactly the orphan a crash would have left. The flag is
/// then cleared here, so what the next station has to reconcile is an ordinary
/// file it once claimed.
///
/// That staging buys a second claim for free, and one nothing else here can
/// reach: a removal that FAILED is a fact about this dispatch, in the same way a
/// teardown failure is.
@Suite
struct AStaleCarrierIsNeverLaunchedThroughJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let deadRules = "DEAD DISPATCH RULES — \(standingSentinel) — nobody may inherit these\n"
    private let liveRules = "LIVE RULES — \(standingSentinel) — the only prose this worker owns\n"

    /// One row whose worker makes its own carrier unremovable, and one ordinary
    /// row for the station that comes afterwards.
    private func configured() throws -> [String: String] {
        let stubborn = try stage.standingWorker("stubborn", alsoDoing: """
        if [ -n "$carrier" ]; then /usr/bin/chflags uchg "$carrier"; fi
        """)
        let ordinary = try stage.standingWorker("ordinary")
        return try stage.configured(stage.standingBackend("dies", running: stubborn)
            + stage.standingBackend("lives", running: ordinary))
    }

    /// Make an orphaned carrier removable again — the state a SIGKILLed station
    /// would have left behind, without the race.
    @discardableResult
    private func clearImmutable(_ path: String) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        task.arguments = ["nouchg", path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    @Test func `records a cleanup it could not perform rather than assuming it happened`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

        let outcome = try standingDispatch("work", to: "dies", prose: deadRules,
                                           in: try configured())

        let witness = stage.witness("stubborn")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(witness.ran, "no worker ran, so no orphan was staged: \(witness.summary)")
        #expect(FileManager.default.fileExists(atPath: witness.carrier), """
            the orphan was never staged — the carrier at `\(witness.carrier)` is gone, so this \
            test proved nothing about a cleanup that fails
            """)

        #expect(outcome.status.contains("standing.cleanup=failed"), """
            cowork could not remove the carrier and its record does not say so. A removal that \
            failed is a fact about this dispatch, in the same way a teardown failure is: \
            \(outcome.status)
            """)

        clearImmutable(witness.carrier)
        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `reconciles the orphan at startup and never launches a worker through it`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let environment = try configured()

        // Station one: leaves a carrier behind, exactly as a SIGKILLed cowork
        // would have.
        let dead = try standingDispatch("work", to: "dies", prose: deadRules, in: environment)
        let orphan = stage.witness("stubborn").carrier
        #expect(!dead.wasRefused, "\(dead.refusal)")
        #expect(FileManager.default.fileExists(atPath: orphan), """
            no orphan was staged, so nothing here is being reconciled
            """)
        #expect(clearImmutable(orphan),
                "the orphan could not be made ordinary again, so the staging is unusable")

        // Station two: a whole new cowork process, meeting the residue.
        let live = try standingDispatch("more work", to: "lives", prose: liveRules,
                                        in: environment)
        let witness = stage.witness("ordinary")

        #expect(!live.wasRefused, """
            the second station refused ordinary work because of residue it should have \
            reconciled: \(live.refusal)
            """)
        #expect(!FileManager.default.fileExists(atPath: orphan), """
            a dead dispatch's prose is still sitting at `\(orphan)` after a fresh station came \
            up and ran work. An agent whose own configuration reads a fixed path would inherit \
            it as its own rules.
            """)
        #expect(witness.carrier != orphan, """
            the live dispatch was handed the dead one's carrier: `\(witness.carrier)`
            """)
        #expect(witness.prose == Data(liveRules.utf8), """
            the live worker read prose that is not its caller's: \(witness.summary)
            """)

        clearImmutable(orphan)
        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }
}
//: @use-case:end dispatch.standing.a_carrier_that_outlives_its_dispatch_is_reconciled_and_never_launched_through
