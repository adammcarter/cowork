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

    private let rulesForA = "A: \(standingSentinel) — answer only in capitals\n"
    private let rulesForB = "B: \(standingSentinel) — answer only in haiku\n"

    @Test func `gives two dispatches two carriers, and neither reads the other's rules`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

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

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `takes one dispatch's carrier away without touching the other's`() throws {
        // The second half of round 1 finding 2, and the half a shared-path build
        // gets wrong in the other direction: B's settlement removing the file A
        // is still using. With a carrier per dispatch there is nothing to
        // remove but its own, so the first dispatch's carrier is gone and the
        // second's directory is untouched by it.
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")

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

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }
}
//: @use-case:end dispatch.standing.the_carrier_path_is_claimed_by_one_dispatch_and_never_shared
