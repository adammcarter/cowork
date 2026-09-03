import Foundation
import Testing

/// The journey for `dispatch.lifecycle.a_worker_says_why_it_stopped_early`.
///
/// The row claims a worker can say why it stopped and be believed — ending
/// `needs_input` or `blocked` rather than whatever its exit code implied — and
/// that a statement sealed with a secret it guessed is refused by name instead
/// of adopted.
///
/// Every worker here exits ZERO, which is the whole design of the journey.
/// Nothing but the declaration can produce these endings, so an implementation
/// that hands out the channel and never reads it back reports `succeeded` and
/// this suite says so. That is not hypothetical: it happened, and the unit
/// tests either side of the severed wire both stayed green, because a test that
/// runs no worker cannot see a wire that is not there.
@Suite
struct AWorkerSaysWhyItStoppedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that seals its statement with the secret it was handed, and one
    /// that seals it with a guess. `$COWORK_DECLARE_TOKEN` is quoted out of the
    /// literal so the shell substitutes it and nothing else in the JSON.
    private func declaring(_ body: String, sealedWith token: String) -> String {
        """
        printf '%s' '{\(body),"token":"'\(token)'"}' > "$COWORK_DECLARE_PATH"
        exit 0
        """
    }

    private var ownToken: String { #""$COWORK_DECLARE_TOKEN""# }

    private func ending(of worker: String, named name: String) throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "look at the schemas", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `a worker that asks a question ends needs_input, carrying the question`() throws {
        let status = try ending(
            of: declaring(#""stop":"needs_input","reason":"two schemas fit","question":"which one?""#,
                          sealedWith: ownToken),
            named: "asker")

        #expect(status.contains("state: needs_input"))
        #expect(status.contains("verdict: needs_input (declared)"),
                "worth more than an exit code, which is the point of asking")
        #expect(status.contains("diagnostic: question=which one?"),
                "the answer has something to answer")
    }

    @Test func `a worker that lacked a grant ends blocked`() throws {
        let status = try ending(
            of: declaring(#""stop":"blocked","reason":"no credential for the registry""#,
                          sealedWith: ownToken),
            named: "stuck")

        #expect(status.contains("state: blocked"),
                "not answerable by continuing — what must change is the grant")
        #expect(status.contains("verdict: blocked (declared)"))
    }

    @Test func `a clean finish that declared nothing is still only succeeded`() throws {
        // The rule that keeps the rest honest: cowork does not go looking for a
        // reason to use a richer word.
        let status = try ending(of: "printf 'all done'\nexit 0", named: "quiet")

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("(exit_code_only)"), "and it says that is all it is worth")
    }

    @Test func `a statement sealed with a guessed secret is refused and still reported`() throws {
        // Role fan-out makes siblings routine, so a worker that could speak for
        // another dispatch would be a worker that could end somebody else's
        // work. The refusal is on the record too: a contested channel is a fact
        // about the run, and burying it would read as a worker that simply did
        // not use one.
        let status = try ending(
            of: declaring(#""stop":"blocked","reason":"I speak for another dispatch""#,
                          sealedWith: "'guessed'"),
            named: "forger")

        #expect(status.contains("state: succeeded"), "the exit code decided it")
        #expect(status.contains("diagnostic: declare.wrong-token"),
                "named, rather than erased")
    }

    @Test func `a truncated statement is refused by name rather than read as silence`() throws {
        let status = try ending(
            of: #"""
            printf '%s' '{"stop":"needs_i' > "$COWORK_DECLARE_PATH"
            exit 0
            """#,
            named: "cutoff")

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("diagnostic: declare.malformed"),
                "the run whose channel broke is the run that needed it")
    }

    @Test func `a declaration never overturns a ceiling the worker then ran into`() throws {
        // Declaring is not a way out of the ceiling. A worker that asked a
        // question and then wedged was still stopped by cowork, and the ending
        // is cowork's rather than the tidy one the worker would have preferred.
        let worker = try stage.script("wedged", """
        printf '%s' '{"stop":"needs_input","reason":"two schemas fit",\
        "question":"which one?","token":"'"$COWORK_DECLARE_TOKEN"'"}' > "$COWORK_DECLARE_PATH"
        sleep 300
        """)
        let environment = try stage.configured(
            stage.backend("wedged", running: worker, ceilingSeconds: 2))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "ask, then hang", "backend": "wedged",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let status = try #require(replies[3]).text
        #expect(status.contains("state: timed_out"))
        #expect(!status.contains("state: needs_input"))
    }
}
