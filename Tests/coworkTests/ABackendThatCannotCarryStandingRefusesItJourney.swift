//: @use-case:dispatch.standing.a_backend_with_no_cowork_operated_mechanism_refuses_and_says_so_first
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.a_backend_with_no_cowork_operated_mechanism_refuses_and_says_so_first`.
///
/// The spike's load-bearing line: of the three CLI agents this user dispatches
/// to, one cannot carry standing prose at all. Codex has no system-prompt
/// mechanism — only `-c key=value` overrides — so the honest answer is a
/// refusal plus `standing=false`, never silent acceptance of rules no worker
/// would ever read.
///
/// Round 2 put a second row in the same bucket, and that is the surprising one:
///
/// ```
///   standing_file + standing_args   cowork operates the mechanism   standing=true
///   standing_file alone             the pointer would live in the   standing=false
///                                   agent's own seeded config,      not-wired
///                                   which cowork cannot observe
///   standing_args alone             a flag with no carrier to       standing=false
///                                   point at — the presence rule    not-wired
///                                   is BOTH keys
///   neither                         no mechanism at all             standing=false
///                                                                   not-wired
/// ```
///
/// `standing=true` for the file-only row would claim a binding — that the
/// agent's external configuration still names this carrier — that cowork has no
/// dispatch-time way to establish. `standing=true` for the flag-only row would
/// claim something simpler and worse: a pointer to a file nobody ever decided
/// the location of.
///
/// And ADR 025 clause 4: absence is a CAPABILITY fact, not a runtime surprise.
/// A caller must be able to find out before dispatching that a backend will
/// refuse, which is why both halves are one row.
@Suite
struct ABackendThatCannotCarryStandingRefusesItJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// One row of each shape, in one file, so the answer has to DERIVE the
    /// capability from the row rather than answer a constant.
    private func configured() throws -> [String: String] {
        try stage.configured(
            stage.standingBackend("wired", running: try stage.standingWorker("wired"))
                + stage.fileOnlyBackend("filed", running: try stage.standingWorker("filed"))
                + stage.argsOnlyBackend("flagged", running: try stage.standingWorker("flagged"))
                + stage.unwiredBackend("bare", running: try stage.standingWorker("bare")))
    }

    @Test(arguments: ["bare", "filed", "flagged"])
    func `refuses standing prose a row cannot carry, before any worker starts`(
        backend: String
    ) throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: backend, prose: conspicuousProse,
                                           in: try configured())

        #expect(outcome.wasRefused, """
            `\(backend)` accepted standing prose it has no way to put in front of a worker, \
            so the caller believes rules are in force that nothing will ever read: \
            \(outcome.status)
            """)
        #expect(outcome.refusal.contains("cli.standing-not-wired"), """
            the refusal does not name the reason, so a caller cannot branch on it without \
            reading English: \(outcome.refusal)
            """)
        #expect(!stage.witness(backend).ran, """
            a worker was started for a dispatch that was refused — and for a backend carrying \
            its task in argv the spawn IS the disclosure
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `dispatches the same prose perfectly well to the row beside them`() throws {
        // The arm that stops the refusals above being satisfied by a build that
        // refuses standing everywhere. One file, three rows, and the difference
        // is the row rather than the request.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "wired", prose: conspicuousProse,
                                           in: try configured())

        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(stage.witness("wired").prose == Data(conspicuousProse.utf8),
                "\(stage.witness("wired").summary)")

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `says which rows will refuse before anybody dispatches to them`() throws {
        let rows = try capabilityRowsRaw(from: try configured())
        #expect(rows.count == 4, "no rows came back, so this proved nothing: \(rows)")

        let wired = try #require(rows["wired"], "\(rows)")
        #expect(wired.contains("standing: true"), """
            the one row whose mechanism cowork itself operates does not report it: \(wired)
            """)
        #expect(wired.contains("cli.standing-unverified"), """
            and it does not say what that is worth: cowork writes the file and can never watch \
            the agent load it: \(wired)
            """)

        for name in ["filed", "flagged", "bare"] {
            let row = try #require(rows[name], "\(rows)")
            #expect(row.contains("standing: false"), """
                `\(name)` reports a standing capability it cannot honour, so a caller \
                discovers the refusal only by dispatching: \(row)
                """)
            #expect(row.contains("cli.standing-not-wired"),
                    "and it does not say why: \(row)")
        }
    }
}
//: @use-case:end dispatch.standing.a_backend_with_no_cowork_operated_mechanism_refuses_and_says_so_first
