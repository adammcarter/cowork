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
///
/// **And the reconciliation has two edges, not one.** Sweeping every carrier in
/// the records root at startup satisfies every "the orphan is gone" assertion
/// perfectly, and takes the rules away from a worker that is still running. So
/// one arm here comes up beside a LIVE dispatch and asserts that its worker can
/// still read its own prose afterwards — the half a build tries hardest to get
/// wrong once it is told to clean up at startup.
@Suite
struct AStaleCarrierIsNeverLaunchedThroughJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let deadRules = "DEAD DISPATCH RULES — \(standingSentinel) — nobody may inherit these\n"
    private let liveRules = "LIVE RULES — \(standingSentinel) — the only prose this worker owns\n"

    /// One row whose worker makes its own carrier unremovable, one ordinary row
    /// for the station that comes afterwards, and one whose worker is still
    /// running — and still reading — while another station starts.
    private func configured() throws -> [String: String] {
        let stubborn = try stage.standingWorker("stubborn", alsoDoing: """
        if [ -n "$carrier" ]; then /usr/bin/chflags uchg "$carrier"; fi
        """)
        let ordinary = try stage.standingWorker("ordinary")
        let patient = try stage.lingeringStandingWorker("patient", holdingSeconds: 8)
        return try stage.configured(stage.standingBackend("dies", running: stubborn)
            + stage.standingBackend("lives", running: ordinary)
            + stage.standingBackend("waits", running: patient))
    }

    /// A whole new cowork process against the same records root, doing the most
    /// ordinary thing a client can do and nothing else.
    ///
    /// `list` rather than `dispatch` on purpose: reconciliation is claimed to
    /// happen AT STARTUP, before any launch, and a station that only ever
    /// reconciled on its way into a dispatch would be indistinguishable from one
    /// that reconciled at startup if the only station ever measured dispatched
    /// something.
    private func aStationThatDispatchesNothing(
        in environment: [String: String]
    ) throws -> [String: Any] {
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_list", ["scope": "global"])],
                              environment: environment)
        return replies[2] ?? [:]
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
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "dies", prose: deadRules,
                                           in: try configured())

        let witness = stage.witness("stubborn")
        // DEFERRED, and registered the moment there is anything to clear. An
        // immutable file is one `JourneyStage` cannot remove, so a throw or a
        // `#require` anywhere below would leave it on this machine's disk for
        // good — the temporary directory outlives the process that made it, and
        // nothing else in this suite can clear the flag.
        defer { clearImmutable(witness.carrier) }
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

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `reconciles the orphan before it serves a single call, having launched nothing`()
        throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try configured()

        // Station one: leaves a carrier behind, exactly as a SIGKILLed cowork
        // would have.
        let dead = try standingDispatch("work", to: "dies", prose: deadRules, in: environment)
        let orphan = stage.witness("stubborn").carrier
        defer { clearImmutable(orphan) }
        #expect(!dead.wasRefused, "\(dead.refusal)")
        #expect(FileManager.default.fileExists(atPath: orphan), """
            no orphan was staged, so nothing here is being reconciled
            """)
        #expect(clearImmutable(orphan),
                "the orphan could not be made ordinary again, so the staging is unusable")

        // Station two: a whole new cowork process, whose first and only
        // interaction is not a dispatch.
        let listed = try aStationThatDispatchesNothing(in: environment)

        #expect(!listed.isError, """
            the second station refused ordinary service because of residue it should have \
            reconciled: \(listed.text)
            """)
        #expect(!FileManager.default.fileExists(atPath: orphan), """
            a dead dispatch's prose is still sitting at `\(orphan)` after a fresh station came \
            up and answered a call. The claim is that the carrier is reconciled AT STARTUP, \
            before any launch — an agent whose own configuration reads a fixed path would \
            otherwise inherit it as its own rules the moment anything did start.
            """)
        #expect(!stage.witness("ordinary").ran && !stage.witness("stubborn").argv.isEmpty, """
            reconciliation must not need a launch to happen: this station started no worker at \
            all, and only the first station's did
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `hands the dispatch after it a carrier holding only its own caller's prose`()
        throws {
        // The other half, and the one the orphan is dangerous for. Deliberately
        // NOT asserted by comparing pathnames: two dispatches getting two
        // pathnames is true by construction of the records layout and is the
        // neighbouring row's claim anyway. What matters here is the BYTES the
        // worker reads — a dead dispatch's rules reaching a live worker is the
        // harm, whatever the file was called.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try configured()

        let dead = try standingDispatch("work", to: "dies", prose: deadRules, in: environment)
        let orphan = stage.witness("stubborn").carrier
        defer { clearImmutable(orphan) }
        #expect(!dead.wasRefused, "\(dead.refusal)")
        #expect(FileManager.default.fileExists(atPath: orphan),
                "no orphan was staged, so nothing here is being reconciled")
        #expect(clearImmutable(orphan),
                "the orphan could not be made ordinary again, so the staging is unusable")

        let live = try standingDispatch("more work", to: "lives", prose: liveRules,
                                        in: environment)
        let witness = stage.witness("ordinary")

        #expect(!live.wasRefused, """
            the second station refused ordinary work because of residue it should have \
            reconciled: \(live.refusal)
            """)
        #expect(witness.prose == Data(liveRules.utf8), """
            the live worker read prose that is not its caller's — a dead dispatch's rules \
            reaching a live worker is the whole harm: \(witness.summary)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `leaves a LIVE dispatch's carrier alone when another station comes up beside it`()
        throws {
        // The other direction, and nothing else in this file can catch it: a
        // build that reconciled by sweeping EVERY carrier it finds at startup
        // passes every assertion above and pulls the rules out from under a
        // worker that is still running.
        //
        //   station A  dispatch ═══════ worker reading ═══════════►
        //   station B              ▲ comes up, sweeps, and must not
        //                            touch a carrier whose dispatch is live
        //
        // The worker reads its carrier, waits while a whole second cowork
        // process starts against the same records root, and reads again. The
        // late reading is the assertion.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try configured()

        var second: [String: Any] = [:]
        var started = false
        let live = try standingDispatch("slow work", to: "waits", prose: liveRules,
                                        in: environment, waitingSeconds: 40,
                                        whileItRuns: {
            started = self.stage.waitForStart(of: "patient")
            second = (try? self.aStationThatDispatchesNothing(in: environment)) ?? [:]
        })

        #expect(!live.wasRefused, "\(live.refusal)")
        #expect(started, """
            the worker never started, so the second station came up beside nothing and this \
            test proved nothing about a live carrier
            """)
        #expect(!second.isError, "the second station refused ordinary service: \(second.text)")

        let late = stage.secondReading(by: "patient")
        #expect(late == Data(liveRules.utf8), """
            a second station came up while this dispatch was still running and its worker can \
            no longer read its own rules. Reconciliation is for carriers whose dispatch is \
            OVER; a sweep that cannot tell a live one from an orphan takes the rules away from \
            work in progress. Found: \
            \(late.map { String(decoding: $0, as: UTF8.self) } ?? "no late reading at all")
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.a_carrier_that_outlives_its_dispatch_is_reconciled_and_never_launched_through
