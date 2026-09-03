//: @use-case:session.a_refused_conversation_never_takes_the_station_with_it
import Foundation
import Testing

/// The journey for `session.a_refused_conversation_never_takes_the_station_with_it`.
///
/// Cowork is a RESIDENT server holding every live dispatch on the machine. So
/// the cost of an invariant refusal is never local: a stale turn id that
/// crashed the station, or a `finish` on a running worker that trapped, would
/// take every unrelated conversation with it — and the caller who typed the bad
/// turn id would never learn that was what happened.
///
/// One session, every refusal the slice adds, in a row. Then the ordinary tools
/// are asked to prove the station is still itself, and the server is left
/// through the front door so its departure can be watched rather than signalled.
@Suite
struct TheStationSurvivesEveryRefusalJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `every invariant refusal leaves the station serving`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(
            stage.interactiveBackend("live",
                                     running: try stage.script("live", echoingSessionWorker))
                + stage.oneShotBackend("plain",
                                       running: try stage.script("plain", "exit 0")))

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            // A real session to abuse.
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "live",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            // 1 · a turn that was never minted
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 99,
                                "message": sessionPayload("a turn nobody minted")]) },
            // 2 · a turn id outside the range entirely
            { replies in .call(id: 5, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 0,
                                "message": sessionPayload("turn zero")]) },
            // 3 · a driver no reviewed registry holds
            { _ in .call(id: 6, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("an unreviewed protocol"),
                          "backend": "plain", "workspace": NSNull(), "interactive": true]) },
            // 4 · a conversation tool aimed at a dispatch that never existed
            { _ in .call(id: 7, "dispatch_finish",
                         ["id": "d_never-existed", "expected_turn_id": 1]) },
            // 5 · a finish naming the wrong shape of turn
            { replies in .call(id: 8, "dispatch_finish",
                               ["id": dispatched(replies, at: 2),
                                "expected_turn_id": "latest"]) },
            // And then the ordinary surface, unharmed.
            { replies in .call(id: 9, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
            { _ in .call(id: 10, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        for id in 4...8 {
            let refused = try #require(outcome.replies[id], "the station stopped answering at \(id)")
            #expect(refused.isError, "request \(id) was accepted: \(refused.text)")
            #expect(refused.text.hasPrefix("refused: "),
                    "request \(id) is a refusal about the request, not a cowork fault: \(refused.text)")
        }

        let survived = try #require(outcome.replies[9]).text
        #expect(fact("state", in: survived) == "awaiting_input",
                "the session five bad requests were aimed at is untouched. \(survived)")
        #expect(fact("awaiting-reply-to-turn", in: survived) == "1",
                "and it still awaits the turn it always awaited. \(survived)")

        let page = ListedPage(try #require(outcome.replies[10]))
        #expect(page.rows.count == 1,
                "one dispatch exists; the refused ones were refused before any record. \(page.raw)")

        #expect(outcome.exitStatus == 0,
                "and the station left through the front door, draining its worker")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end session.a_refused_conversation_never_takes_the_station_with_it
