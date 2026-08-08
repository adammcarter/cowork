//: @use-case:dispatch.next_call.the_next_call_is_a_direction_and_never_an_obligation
import Foundation
import Testing

/// The journey for `dispatch.next_call.the_next_call_is_a_direction_and_never_an_obligation`.
///
/// The line says what to do next. It does not say that nothing else is allowed,
/// and a caller may cancel instead, read the record instead, or walk away.
///
/// It is worth its own row because the shapes that would break it are cheap and
/// plausible. A build that treated the directive as a commitment — refusing a
/// `cancel` on a dispatch it had told somebody to wait for, or requiring the
/// named call before any other — would satisfy every other row in this feature
/// and would take away the one thing an orchestrating agent most needs: the
/// ability to change its mind about work it started.
///
/// So each arm here does the OTHER thing, and asserts that the other thing
/// worked exactly as it always did.
@Suite
struct TheNextCallIsADirectionAndNeverAnObligationJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a caller told to wait may cancel instead, and the cancellation is ordinary`()
        throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("I may change my mind"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "cancel", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        let told = try #require(replies[2]).text
        let stopping = try #require(replies[3])
        let after = try #require(replies[4]).text
        let survivors = processesRecorded(in: pids)
        defer { stopSurvivors(survivors) }

        #expect(directive(in: told) == NextCall.waiting(on: minted(replies, at: 2)),
                "the caller really was told to wait. \(told)")
        #expect(!stopping.isError, """
        and doing something else is not refused, deprecated or warned about — \
        the line is a direction, not a contract the caller signed. \(stopping.text)
        """)
        #expect(fact("state", in: after) == "cancelled",
                "the cancellation is cowork's ordinary ending, unchanged. \(after)")
        #expect(fact("verdict", in: after)?.hasPrefix("cancelled") == true, "\(after)")
        #expect(!survivors.isEmpty,
                "a worker really was there to stop — otherwise `allGone` is vacuously true")
        #expect(allGone(survivors),
                "and it really stopped the worker, which is what makes it a genuine alternative")
        #expect(canaryIsAbsent)
    }

    @Test func `a caller told to wait may read the record instead, and is told again`() throws {
        #expect(canaryIsAbsent)
        // Walking away from the named call costs nothing: the dispatch reaches
        // the ending it was always going to reach, and the directive is still
        // there for a caller that comes back to it. A directive that expired,
        // or that was only ever offered once, would make it an obligation by
        // another route.
        let environment = try stage.configured(stage.backend(
            "unhurried", running: try stage.script("unhurried", """
            sleep 3
            printf '%s\\n' '\(nextCallPayload("finished regardless"))'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("I will not wait"), "backend": "unhurried",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 40]) },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let once = try #require(replies[3]).text
        let again = try #require(replies[4]).text
        let settled = try #require(replies[5]).text

        #expect(directive(in: once) == NextCall.waiting(on: id), "\(once)")
        #expect(directive(in: again) == NextCall.waiting(on: id), """
        Asked twice, told twice. A directive that appeared only on first reading \
        would leave the second reader with the silence that means `finished`. \
        \(again)
        """)
        #expect(fact("state", in: settled) == "succeeded",
                "the work carried on regardless of which call was made. \(settled)")
        #expect(spokenOnStdout(settled).contains(nextCallPayload("finished regardless")),
                "\(settled)")
        #expect(!directs(settled), "and now there is nothing to do. \(settled)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.the_next_call_is_a_direction_and_never_an_obligation
