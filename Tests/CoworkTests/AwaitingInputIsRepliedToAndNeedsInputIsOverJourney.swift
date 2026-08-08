//: @use-case:dispatch.next_call.awaiting_input_is_replied_to_and_needs_input_is_over
import Foundation
import Testing

/// The journey for `dispatch.next_call.awaiting_input_is_replied_to_and_needs_input_is_over`.
///
/// ```
///   awaiting_input   a worker STILL RUNNING, waiting for a person   →  reply
///   needs_input      a worker that HAS GONE                         →  (nothing)
/// ```
///
/// One underscore apart. They both mean "cowork is waiting for a person", and
/// they differ on the only thing an orchestrator needs to know: whether replying
/// is possible at all. **A build that keyed on the NAME rather than on
/// `isTerminal` gets this exactly backwards** — it would put a `reply` directive
/// on the one where replying is refused, and none on the one where it works.
///
/// So both are staged in one suite, against real workers, and the two answers
/// are compared rather than merely asserted. A suite that checked them in
/// separate files could have each arm pass against a build that had simply
/// swapped them, if either arm's expectation were ever loosened.
@Suite
struct AwaitingInputIsRepliedToAndNeedsInputIsOverJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A session that reaches `awaiting_input` and stays there, alongside one
    /// that reaches `needs_input` and is over. Two configurations, two workers,
    /// one suite — because the claim is about the DIFFERENCE.
    ///
    /// It takes TWO turns and hands back both, because the derivation claim —
    /// the turn is read off the record rather than counted — needs two different
    /// turn numbers out of one conversation.
    private func live() throws -> (id: String, held: String, secondTurn: String) {
        let environment = try stage.configured(stage.interactiveBackend(
            "still-here", running: try stage.script("still-here", echoingSessionWorker)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("turn one"), "backend": "still-here",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "reply",
                               ["id": minted(replies, at: 2), "expected_turn_id": 1,
                                "message": nextCallPayload("turn two")]) },
            { replies in .call(id: 5, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 6, "finish",
                               ["id": minted(replies, at: 2), "expected_turn_id": 2]) },
        ], environment: environment)
        return (minted(replies, at: 2), replies[3]?.text ?? "", replies[5]?.text ?? "")
    }

    private func gone() throws -> (id: String, ended: String) {
        let environment = try stage.configured(stage.interactiveBackend(
            "has-left", running: try stage.script("has-left", terminallyDeclaringSessionWorker(
                "needs_input", reason: nextCallPayload("two schemas fit"),
                question: "which one?"))))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("turn one"), "backend": "has-left",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment)
        return (minted(replies, at: 2), replies[3]?.text ?? "")
    }

    @Test func `a worker still holding the pipe is directed to reply and a worker that has gone is not`()
        throws
    {
        #expect(canaryIsAbsent)
        let waiting = try live()
        let over = try gone()

        // The staging first. Without these two, the comparison below could be
        // satisfied by a build that never reached either state.
        #expect(fact("state", in: waiting.held) == "awaiting_input", "\(waiting.held)")
        #expect(fact("state", in: over.ended) == "needs_input", "\(over.ended)")

        let turn = try #require(fact(NextCall.awaitedTurn, in: waiting.held),
                                "a live session publishes the turn it awaits. \(waiting.held)")
        #expect(directive(in: waiting.held) == NextCall.replying(to: waiting.id, answering: turn),
                "a person can answer this one, and the call that does it is named. \(waiting.held)")
        #expect(!directs(over.ended), """
        `needs_input` is terminal and its name says the opposite. A `reply` \
        directive here would send an agent to talk to a process that exited \
        minutes ago — and `reply` would refuse it, leaving the agent with a \
        refusal it was instructed to earn. \(over.ended)
        """)
        #expect(directive(in: waiting.held) != directive(in: over.ended), """
        Two states one underscore apart, and they must never answer the same. \
        A build reading the NAME rather than `isTerminal` has them backwards.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the turn the directive names is read back, never counted`() throws {
        #expect(canaryIsAbsent)
        let waiting = try live()

        let later = waiting.secondTurn
        let first = try #require(fact(NextCall.awaitedTurn, in: waiting.held))
        let second = try #require(fact(NextCall.awaitedTurn, in: later),
                                  "the conversation moved on. \(later)")

        #expect(first == "1" && second == "2",
                "one accepted reply, one new turn — the staging holds. \(later)")
        #expect(directive(in: later) == NextCall.replying(to: waiting.id, answering: second),
                """
                The turn travels with the directive and MOVES with the \
                conversation. A build that hard-coded turn 1, or counted its own \
                replies, hands a caller a stale turn and `reply` refuses it. \
                \(later)
                """)
        #expect(directive(in: later) != directive(in: waiting.held),
                "so the two turns are not one answer wearing two labels")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.awaiting_input_is_replied_to_and_needs_input_is_over
