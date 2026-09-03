//: @use-case:dispatch.next_call.awaiting_input_names_a_requirement_and_never_a_call
import Foundation
import Testing

/// The journey for `dispatch.next_call.awaiting_input_names_a_requirement_and_never_a_call`.
///
/// **RED's first pass pinned a `reply` directive here. It could not have been
/// executed.** Two findings landed on it, and RED's own reading of
/// `main.swift:822-826` confirmed the second:
///
/// ```
///   the message      only a person can supply it. A directive is a call ready
///                    to make; an agent obeying one it cannot complete must
///                    invent the answer, send an empty one, or disobey
///
///   the turn         `reply` REFUSES without an `expected_turn_id`, and there
///                    is deliberately no `latest` shortcut, so a partial call
///                    is not a call
/// ```
///
/// The design's own second attempt put `{"message":null}` under `next:` while
/// claiming arguments there are complete and ready to call — a template wearing
/// an executable's clothes. So the rule now: **a continuation needing a fact
/// from outside cowork is not a `next:` at all.** It is its own statement, and
/// the caller forms the call once the person has answered.
///
/// ```
///   awaiting_input   awaiting-input: …   a REQUIREMENT. No call.
///   needs_input      needs-input: …      a REASON. No call. Worker gone.
/// ```
///
/// One underscore apart, opposite meanings, and now BOTH say something while
/// neither names a call — which is a harder thing to get right than v1's
/// "one names `reply`, one is silent", and a build that swapped them still
/// fails, because what they say differs.
@Suite
struct AwaitingInputNamesARequirementAndNeverACallJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let goneReason = nextCallPayload("two schemas fit and I cannot choose")

    /// A session that reaches `awaiting_input` and stays there.
    private func waiting() throws -> (id: String, held: String) {
        let environment = try stage.configured(stage.interactiveBackend(
            "still-here", running: try stage.script("still-here", echoingSessionWorker)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("turn one"), "backend": "still-here",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_finish",
                               ["id": minted(replies, at: 2), "expected_turn_id": 1]) },
        ], environment: environment)
        return (minted(replies, at: 2), replies[3]?.text ?? "")
    }

    /// A session whose worker declared a terminal stop and left.
    private func gone() throws -> (id: String, ended: String) {
        let environment = try stage.configured(stage.interactiveBackend(
            "has-left", running: try stage.script("has-left", terminallyDeclaringSessionWorker(
                "needs_input", reason: goneReason, question: "which one?"))))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("turn one"), "backend": "has-left",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment)
        return (minted(replies, at: 2), replies[3]?.text ?? "")
    }

    @Test func `a worker waiting for a person is named as a requirement, never as a call`()
        throws
    {
        #expect(canaryIsAbsent)
        let live = try waiting()

        #expect(fact("state", in: live.held) == "awaiting_input",
                "the staging holds: a live worker between turns. \(live.held)")
        #expect(states(NextCall.awaitingInput, in: live.held), """
        Something has to be said. A live worker holding the pipe with an entirely \
        silent reply is the stranding this slice exists to end — the caller has \
        no way to learn that a person is what the dispatch is waiting on. \
        \(live.held)
        """)
        #expect(!directs(live.held), """
        And it is NOT a call. `reply` needs a message only a person can supply \
        and an `expected_turn_id` it refuses without, so a directive here would \
        be an instruction no agent could carry out — it would have to invent the \
        answer, send an empty one, or disobey. \(live.held)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a live requirement and a dead worker's reason are different statements`() throws {
        #expect(canaryIsAbsent)
        let live = try waiting()
        let over = try gone()

        #expect(fact("state", in: live.held) == "awaiting_input", "\(live.held)")
        #expect(fact("state", in: over.ended) == "needs_input", "\(over.ended)")

        #expect(states(NextCall.awaitingInput, in: live.held)
                && !states(NextCall.awaitingInput, in: over.ended), """
        A worker that has GONE is not waiting for anything. Reporting it as \
        awaiting input would send an agent to fetch an answer for a process that \
        exited minutes ago. \(over.ended)
        """)
        #expect(fact(NextCall.needsInput, in: over.ended) == goneReason
                && !states(NextCall.needsInput, in: live.held), """
        And a worker still holding the pipe has declared no reason for stopping, \
        because it has not stopped. \(live.held)
        """)
        #expect(!directs(live.held) && !directs(over.ended),
                "neither names a call, and for two entirely different reasons")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.awaiting_input_names_a_requirement_and_never_a_call
