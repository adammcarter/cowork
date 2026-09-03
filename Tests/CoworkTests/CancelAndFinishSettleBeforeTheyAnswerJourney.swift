//: @use-case:dispatch.next_call.cancel_and_finish_settle_before_they_answer
import Foundation
import Testing

/// The journey for `dispatch.next_call.cancel_and_finish_settle_before_they_answer`.
///
/// **RED's first pass asserted these two carry no directive, as a rule. It had
/// no right to.** Round one, finding 11: v1 excluded `cancel` because it "leaves
/// nothing pending" and `finish` because it is "complete on return", and neither
/// was ever established. Under this repository's own governing rule — cowork
/// never states what it has not established — an unearned exclusion is the same
/// class of mistake as an unearned inclusion, and RED repeating it in a test
/// would have frozen the guess into the acceptance contract.
///
/// So the carrier set is DERIVED now: **any tool that can return while its
/// dispatch is still live carries a directive.** That makes the question about
/// `cancel` and `finish` a measurable postcondition rather than an opinion, and
/// this suite is the measurement the design says is missing:
///
/// ```
///   PROVEN, and carriers follow    dispatch · follow_up · wait · status · reply
///   UNPROVEN, therefore OPEN       cancel · finish
/// ```
///
/// **This suite asserts the POSTCONDITION and deliberately asserts nothing about
/// the directive.** If both tools answer with their dispatch already settled,
/// the provisional exclusion is earned and can be stated as fact. If either
/// answers while its dispatch is still live, the exclusion is wrong and the
/// design changes rather than the test. Either result is a decision the
/// measurement makes; guessing which is what got us here.
@Suite
struct CancelAndFinishSettleBeforeTheyAnswerJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `cancel answers with its dispatch already settled`() throws {
        #expect(canaryIsAbsent)
        // The repro finding 11 named: cancel a worker that is genuinely running,
        // so process termination and record settlement have something real to
        // lag behind. A stub returning instantly could not tell the two answers
        // apart.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("stop me"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "dispatch_cancel", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        let survivors = processesRecorded(in: pids)
        defer { stopSurvivors(survivors) }
        let live = try #require(replies[3]).text
        let stopping = try #require(replies[4])

        #expect(NextCall.liveStates.contains(fact("state", in: live) ?? ""),
                "the staging holds: it was genuinely running before it was stopped. \(live)")
        #expect(!stopping.isError, "\(stopping.text)")
        #expect(NextCall.terminalStates.contains(fact("state", in: stopping.text) ?? ""), """
        THE MEASUREMENT. `cancel` answering with a state that is still live would \
        mean work is pending when it returns — and excluding it from the carriers \
        would leave that caller with nothing, which is the whole bug this slice \
        exists to fix. If this fails, the design changes and not this test. \
        \(stopping.text)
        """)
        #expect(!survivors.isEmpty && allGone(survivors),
                "and the worker really is gone, which is the other half of settled")
        #expect(canaryIsAbsent)
    }

    @Test func `finish answers with its dispatch already settled`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("turn one"), "backend": "chatty",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_finish",
                               ["id": minted(replies, at: 2), "expected_turn_id": 1]) },
        ], environment: environment)

        let held = try #require(replies[3]).text
        let closing = try #require(replies[4])

        #expect(fact("state", in: held) == "awaiting_input",
                "the staging holds: a live conversation to close. \(held)")
        #expect(!closing.isError, "\(closing.text)")
        #expect(NextCall.terminalStates.contains(fact("state", in: closing.text) ?? ""), """
        THE MEASUREMENT, and the shape finding 11 named for this one: a `finish` \
        that closes the worker's input and returns while the worker computes on \
        would be excluded from the carriers while leaving work in flight. \
        \(closing.text)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.cancel_and_finish_settle_before_they_answer
