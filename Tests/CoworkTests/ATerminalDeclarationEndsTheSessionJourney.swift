//: @use-case:session.a_worker_that_has_gone_never_reads_as_one_still_waiting
import Foundation
import Testing

/// The journey for `session.a_worker_that_has_gone_never_reads_as_one_still_waiting`.
///
/// One physical declaration channel, two disjoint kinds of message, and the
/// whole feature rests on keeping them apart:
///
///     turn_result(n, succeeded)  →  awaiting_input   the worker is STILL THERE
///     turn_result(n, failed)     →  failed           the dispatch is over
///     needs_input                →  needs_input      the worker is GONE
///     blocked                    →  blocked          the worker is GONE
///
/// `needs_input` and `awaiting_input` are the pair that would be easiest to
/// collapse and most expensive to have collapsed. They both mean "cowork is
/// waiting for a person", and they differ on the only thing an orchestrator
/// needs to know: whether replying is possible at all. A build that aliased
/// them would leave a caller replying into a dispatch whose worker exited
/// minutes ago, and reading an admission for it.
@Suite
struct ATerminalDeclarationEndsTheSessionJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Open a session against a worker that declares something terminal on its
    /// first turn, then hold for the ending and try to answer it anyway.
    private func declaring(_ worker: String, named name: String) throws
        -> [Int: [String: Any]] {
        let environment = try stage.configured(stage.interactiveBackend(
            name, running: try stage.script(name, worker)))
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": name,
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("answering a worker that has gone")]) },
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    @Test func `a worker that asks a question inside a session ends the session`() throws {
        let replies = try declaring(
            terminallyDeclaringSessionWorker("needs_input",
                                             reason: "two schemas fit",
                                             question: "which one?"),
            named: "asker")
        let ended = try #require(replies[3]).text

        #expect(fact("state", in: ended) == "needs_input",
                "terminal, and it does not await another reply. \(ended)")
        #expect(fact("state", in: ended) != "awaiting_input",
                "the two words are the live-versus-gone distinction, not synonyms. \(ended)")
        #expect(fact("verdict", in: ended) == "needs_input (declared)",
                "the worker's own account, worth more than an exit code. \(ended)")
    }

    @Test func `a worker that lacked a grant inside a session ends blocked`() throws {
        let replies = try declaring(
            terminallyDeclaringSessionWorker("blocked",
                                             reason: "no credential for the registry"),
            named: "stuck")
        let ended = try #require(replies[3]).text

        #expect(fact("state", in: ended) == "blocked",
                "blocked never becomes an alias for awaiting_input. \(ended)")
    }

    @Test func `a failed turn ends the dispatch rather than returning it to the caller`() throws {
        // ADR 018 clause 2: only a SUCCESSFUL interactive turn moves to
        // `awaiting_input`. The station stays the claimant — the worker
        // reported an outcome, it did not choose a destination.
        let replies = try declaring(failingSessionWorker, named: "sours")
        let ended = try #require(replies[3]).text

        #expect(fact("state", in: ended) == "failed", "\(ended)")
        #expect(fact("state", in: ended) != "awaiting_input",
                "a failed turn is a dispatch ending, not a pause. \(ended)")
    }

    @Test func `replying to a session that has ended is refused and records the attempt`() throws {
        // ADR 018 clause 13: an illegal transition is refused AND RECORDED. A
        // silent no-op would leave a caller believing a message is in flight to
        // a worker that is not there.
        let replies = try declaring(
            terminallyDeclaringSessionWorker("needs_input",
                                             reason: "two schemas fit",
                                             question: "which one?"),
            named: "asker")
        let refused = try #require(replies[4])
        let after = try #require(replies[5]).text

        #expect(refused.isError, "\(refused.text)")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(fact("state", in: after) == "needs_input",
                "and the ending that stood is untouched by the attempt. \(after)")
        #expect(!after.contains("answering a worker that has gone"),
                "no bytes were released to a worker that has gone. \(after)")
    }
}
//: @use-case:end session.a_worker_that_has_gone_never_reads_as_one_still_waiting
