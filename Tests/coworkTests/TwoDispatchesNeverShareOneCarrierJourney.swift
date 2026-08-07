//: @use-case:dispatch.standing.the_carrier_path_is_claimed_by_one_dispatch_and_never_shared
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.the_carrier_path_is_claimed_by_one_dispatch_and_never_shared`.
///
/// **Round 1 finding 2.** The documented carrier was one mutable pathname, so
/// two overlapping dispatches resolved to the same file:
///
/// ```
///   A writes its rules ─┐
///                       ├─ one pathname
///   B writes its rules ─┘
///        │
///        ├── A now reads B's rules
///        └── and B's settlement deletes the file A is still using
/// ```
///
/// The fix is that the path is CLAIMED before launch rather than merely
/// written, and this is the claim measured from the outside: two dispatches into
/// one station get two carriers, each under its own dispatch's directory, and
/// each holding only its own caller's prose.
///
/// One station for both, deliberately. `converse` starts a fresh cowork per
/// conversation, so two separate calls would measure two processes — and
/// whatever the first left behind died with it, which is exactly the collision
/// this row exists to catch.
@Suite
struct TwoDispatchesNeverShareOneCarrierJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Two rows running two DIFFERENT worker scripts, so each dispatch writes
    /// its witness to its own files and neither can be read as the other's.
    private func configured() throws -> [String: String] {
        let first = try stage.standingWorker("first")
        let second = try stage.standingWorker("second")
        return try stage.configured(stage.standingBackend("alpha", running: first)
            + stage.standingBackend("beta", running: second))
    }

    /// The same two rows, except A's worker LINGERS: it reads its carrier, waits
    /// while B is dispatched beside it, and then reads again.
    ///
    /// A worker that read once and exited cannot be harmed by anything B does,
    /// so with one the finding this row exists for is unreachable however the
    /// build behaves.
    private func configuredWithALingeringFirst() throws -> [String: String] {
        let first = try stage.lingeringStandingWorker("lingering")
        let second = try stage.standingWorker("second")
        return try stage.configured(stage.standingBackend("alpha", running: first)
            + stage.standingBackend("beta", running: second))
    }

    private let rulesForA = "A: \(standingSentinel) — answer only in capitals\n"
    private let rulesForB = "B: \(standingSentinel) — answer only in haiku\n"

    @Test func `gives two dispatches two carriers, and neither reads the other's rules`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let (a, b) = try twoStandingDispatches(
            (task: "one", backend: "alpha", prose: rulesForA),
            then: (task: "two", backend: "beta", prose: rulesForB),
            in: try configured())

        #expect(!a.wasRefused && !b.wasRefused, "\(a.refusal) / \(b.refusal)")
        let first = stage.witness("first")
        let second = stage.witness("second")
        #expect(first.ran && second.ran,
                "both dispatches must have run: \(first.summary) / \(second.summary)")

        #expect(first.carrier != second.carrier, """
            both dispatches were handed the same pathname `\(first.carrier)`, so the second \
            overwrote the first's rules and its settlement will delete them
            """)
        #expect(realPath(first.carrier).contains("/\(a.id)/"), """
            `\(first.carrier)` is not under dispatch \(a.id)'s own directory
            """)
        #expect(realPath(second.carrier).contains("/\(b.id)/"), """
            `\(second.carrier)` is not under dispatch \(b.id)'s own directory
            """)

        #expect(first.prose == Data(rulesForA.utf8),
                "the first worker read something other than its own caller's prose")
        #expect(second.prose == Data(rulesForB.utf8),
                "the second worker read something other than its own caller's prose")

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `keeps a running worker's rules unchanged while a second dispatch starts`() throws {
        // ROUND 1 FINDING 2, staged where it actually lives. The finding is
        // about a WINDOW: A is still running when B arrives, so B either
        // overwrites the rules A is reading or deletes the file A still needs.
        //
        //   A ═══════════════════════════════════►   ① reads its rules
        //         B ──────────────►                  ② and reads them again
        //                                               after B has been and gone
        //
        // A's worker reads its carrier, waits while B is dispatched into the
        // same station, and reads again. The two readings must be the same bytes
        // and they must be A's — a build sharing one pathname gives the second
        // reading B's rules, and a build whose settlement deletes by name gives
        // no second reading at all.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try configuredWithALingeringFirst()

        var aWasRunningWhenBArrived = false
        let (a, b) = try twoStandingDispatches(
            (task: "one", backend: "alpha", prose: rulesForA),
            then: (task: "two", backend: "beta", prose: rulesForB),
            in: environment,
            afterFirstStarts: { aWasRunningWhenBArrived = self.stage.waitForStart(of: "lingering") })

        #expect(!a.wasRefused && !b.wasRefused, "\(a.refusal) / \(b.refusal)")
        #expect(aWasRunningWhenBArrived, """
            A's worker never started, so B was not dispatched into any window at all and this \
            test proved nothing about an overlap
            """)

        let lingering = stage.witness("lingering")
        #expect(lingering.prose == Data(rulesForA.utf8), """
            A's worker did not read its own caller's rules even the FIRST time: \
            \(lingering.summary)
            """)

        let again = stage.secondReading(by: "lingering")
        #expect(again == Data(rulesForA.utf8), """
            A read its rules a second time, with B dispatched in between, and got something \
            else. It must still be A's own prose and still be there at all — B overwriting the \
            pathname, or B's settlement removing it, is exactly the collision a claimed carrier \
            prevents. Found: \
            \(again.map { String(decoding: $0, as: UTF8.self) } ?? "no second reading at all")
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `takes one dispatch's carrier away without touching the other's`() throws {
        // The second half of round 1 finding 2, and the half a shared-path build
        // gets wrong in the other direction: B's settlement removing the file A
        // is still using. With a carrier per dispatch there is nothing to
        // remove but its own, so the first dispatch's carrier is gone and the
        // second's directory is untouched by it.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let (a, b) = try twoStandingDispatches(
            (task: "one", backend: "alpha", prose: rulesForA),
            then: (task: "two", backend: "beta", prose: rulesForB),
            in: try configured())

        #expect(!a.wasRefused && !b.wasRefused, "\(a.refusal) / \(b.refusal)")
        let first = stage.witness("first")
        let second = stage.witness("second")
        #expect(first.ran && second.ran, "\(first.summary) / \(second.summary)")

        for (dispatch, witness) in [(a, first), (b, second)] {
            #expect(!FileManager.default.fileExists(atPath: witness.carrier), """
                dispatch \(dispatch.id) settled and its prose is still on disk at \
                `\(witness.carrier)`
                """)
            #expect(dispatch.status.contains("standing.cleanup=removed"), """
                and the removal is not recorded as something cowork observed: \(dispatch.status)
                """)
        }

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.the_carrier_path_is_claimed_by_one_dispatch_and_never_shared
