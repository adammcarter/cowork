//: @use-case:dispatch.verdict.a_verdict_says_how_much_it_is_worth
import Foundation
import Testing

/// The journey for `dispatch.verdict.a_verdict_says_how_much_it_is_worth`.
///
/// The row claims a verdict carries its own worth. A backend whose only
/// evidence is an exit status produces a verdict marked as exactly that, so
/// "the process ended cleanly" can never be read as "the worker said it
/// finished the job".
///
/// Proving it needs a real process because the failure it guards against is
/// silent: a strength that is computed correctly and then dropped somewhere
/// between the verdict and the caller leaves a `succeeded` that looks like the
/// worker's own account of its work. Only the text a caller actually receives
/// can show the qualification survived the whole way out, and these workers
/// declare nothing — so anything richer than `exit_code_only` here would be
/// cowork inventing evidence.
@Suite
struct AVerdictSaysWhatItIsWorthJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func ending(of worker: String, named name: String) throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "do the work and say nothing about it", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `a success from an exit status alone says that is all it is`() throws {
        // The worker claims, in words, to have finished the job. Cowork has no
        // way to read that and must not appear to: the claim is transcript, and
        // the verdict beside it stays worth exactly one number.
        let status = try ending(of: """
        printf 'TASK COMPLETE. All acceptance criteria met.'
        exit 0
        """, named: "boaster")

        #expect(status.contains("verdict: succeeded (exit_code_only)"))
        #expect(!status.contains("(declared)"),
                "nothing the worker printed can promote a verdict")
    }

    /// The other half of the row, and the half nothing here could see.
    ///
    /// Both workers above declare NOTHING, and the only claim this suite made
    /// about `declared` was that it is ABSENT. A row promising that a statement
    /// and a number are told apart was verified by a suite in which one of the
    /// two never occurred: every assertion still held with the promotion
    /// removed, because there was nothing to promote.
    ///
    /// This worker goes through the reviewed declaration channel — the one door
    /// into cowork from inside a worker — so its answer is evidence rather than
    /// prose. Read at exit-code strength instead, a caller downgrades a real
    /// statement to a guess and cannot tell a worker that stopped to ask a
    /// question from a process that merely stopped.
    @Test func `a verified statement is worth more than the number beside it`() throws {
        let status = try ending(of: """
        printf '%s' '{"stop":"needs_input","reason":"two schemas fit",\
        "question":"which one?","token":"'"$COWORK_DECLARE_TOKEN"'"}' > "$COWORK_DECLARE_PATH"
        exit 0
        """, named: "declarer")

        #expect(status.contains("state: needs_input"), """
        the worker declared through the channel it was handed and the ending does not say so: \
        \(status)
        """)
        #expect(status.contains("verdict: needs_input (declared)"), """
        the verdict is not marked as the worker's own verified statement. `declared` is the only \
        thing separating an answer cowork READ from one it INFERRED from an exit status — and \
        this worker exited 0, so at exit-code strength it reads as a plain success: \(status)
        """)
        #expect(!status.contains("verdict: needs_input (exit_code_only)"), """
        a statement made through the reviewed channel was reported at the strength of the number \
        that happened to sit beside it: \(status)
        """)
        // Presence, not just the strength word: the statement's own content has
        // to arrive too, or `declared` is a label on nothing.
        #expect(status.contains("diagnostic: reason=two schemas fit"), "\(status)")
        #expect(status.contains("diagnostic: question=which one?"), """
        the question is what makes `needs_input` answerable; without it the caller is told to \
        respond and given nothing to respond to: \(status)
        """)
    }

    @Test func `a failure from an exit status alone is qualified the same way`() throws {
        // The qualification is not a decoration on good news. A caller deciding
        // how much to trust a failure needs to know it was read from a number
        // too — this worker's exit says nothing about whether it tried.
        let status = try ending(of: "exit 3", named: "quiet-failure")

        #expect(status.contains("verdict: failed (exit_code_only)"))
        #expect(!status.contains("(declared)"))
    }
}
//: @use-case:end dispatch.verdict.a_verdict_says_how_much_it_is_worth
