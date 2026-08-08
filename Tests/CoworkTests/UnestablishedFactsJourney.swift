import Foundation
import Testing

/// The journey for `dispatch.observe.what_cowork_has_not_looked_at_says_so`.
///
/// The row claims cowork never fills absent evidence in with success. A
/// question nobody has finished asking reads `pending`; one closed without
/// being asked reads `unchecked`; and a caller waits on the first and not the
/// second, so collapsing them would leave a client either polling for ever or
/// trusting a check that never happened. There is deliberately no `clean` for
/// containment anywhere in this build, because nothing here performs the
/// discovery a clean result would rest on.
///
/// It needs a real worker for a plain reason: `pending` and `unchecked` are the
/// same dispatch at two different moments, and there is no such thing as a
/// moment DURING a stub.
///
/// One of the row's outcomes is NOT proven here, and it is a disagreement
/// rather than an omission. The row says whether the worker's streams were seen
/// to end is its own field and is what tells "cowork watched this worker" from
/// "nobody looked". That field exists on the record and `status` never renders
/// it, so no caller can read it and no journey through these tools can show it.
@Suite
struct UnestablishedFactsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `an open question reads pending and a closed one reads unchecked`() throws {
        let environment = try stage.configured(
            stage.backend("deliberate", running: try stage.script("deliberate", """
            sleep 3
            printf 'eventually'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "take a moment", "backend": "deliberate",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "status", ["id": identifier(replies[2])]) },
            { replies in .call(id: 4, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let live = try #require(replies[3]).text
        #expect(live.contains("containment: pending"),
                "nobody has finished with it, so the question is still open")
        #expect(live.contains("output: pending"),
                "and nothing has drained yet either")

        let settled = try #require(replies[4]).text
        #expect(settled.contains("containment: unchecked"),
                "closed without being asked — a different answer, acted on differently")
        #expect(settled.contains("output: complete"),
                "which is a finished answer, and not the same as no transcript being present")

        for rendering in [live, settled] {
            #expect(!rendering.contains("clean"),
                    "a value that can never be earned is a value waiting to be misread")
        }
    }

    @Test func `a verdict carries how much it is worth rather than leaving it to be inferred`()
        throws
    {
        // Two endings, of two different strengths, from two workers that both
        // exited zero. Without the provenance a caller would have to read the
        // prose to know whether cowork measured this or was told it.
        let declared = try stage.script("declared", """
        printf '%s' '{"stop":"blocked","reason":"no credential","token":"'"$COWORK_DECLARE_TOKEN"'"}' \
        > "$COWORK_DECLARE_PATH"
        exit 0
        """)
        let environment = try stage.configured(
            stage.backend("measured", running: try stage.script("measured", "exit 0"))
            + stage.backend("spoken", running: declared))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "just finish", "backend": "measured", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch",
                         ["task": "say why you stopped", "backend": "spoken",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 5, "wait",
                               ["id": identifier(replies[3]), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(try #require(replies[4]).text.contains("verdict: succeeded (exit_code_only)"),
                "read off an exit status, and it says so")
        #expect(try #require(replies[5]).text.contains("verdict: blocked (declared)"),
                "the worker's own account, which is worth more")
    }
}
