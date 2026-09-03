//: @use-case:dispatch.output.output_bytes_can_never_become_a_verdict
import Foundation
import Testing

/// The journey for `dispatch.output.output_bytes_can_never_become_a_verdict`.
///
/// The whole reason retained output may be dropped without ceremony is that
/// nothing depends on it. If stdout could establish an outcome, then losing
/// stdout would make `succeeded` unprovable, and every decision about
/// discarding bytes would have to be reconsidered from the ground up.
///
/// Round 4 checked the algorithm and it holds: the verdict is decided from the
/// deadline, the declaration, the signal and the exit status, and never from
/// the transcripts. Round 5 then made the sharper point — the type still HANDS
/// the transcripts to verdict construction, so today's behaviour is not
/// tomorrow's guarantee.
///
/// A journey cannot assert what a future build will not compile. What it can do
/// is pin the property that firewall exists to protect, at the surface a caller
/// actually reads, so that any build which starts deriving an outcome from
/// discardable bytes fails here first.
@Suite
struct OutputBytesCannotBecomeAVerdictJourney {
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
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: print, do not declare", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    @Test func `a declaration printed on stdout is output and nothing else`() throws {
        #expect(canaryIsAbsent)
        // Not a forgery: this is the dispatch's OWN token, perfectly formed,
        // exactly what the channel would have accepted. The only thing wrong
        // with it is the route — and the route is the whole rule.
        let status = try ending(of: """
        printf '%s' '{"stop":"needs_input","reason":"OUTPUT JOURNEY: which schema?",\
        "question":"which one?","token":"'"$COWORK_DECLARE_TOKEN"'"}'
        exit 0
        """, named: "stdoutdeclarer")

        #expect(status.contains("state: succeeded"), """
        stdout decided an ending. the declaration arrives on its own sealed channel, and a \
        build that reads one off the transcript has joined the two planes that everything \
        else here depends on being separate: \(status.prefix(400))
        """)
        #expect(status.contains("(exit_code_only)"),
                "and it is worth exactly what an exit status is worth")
        #expect(!status.contains("state: needs_input"))
        #expect(!status.contains("(declared)"))
        #expect(canaryIsAbsent)
    }

    @Test func `a declaration printed on stderr is output and nothing else`() throws {
        let status = try ending(of: """
        printf '%s' '{"stop":"blocked","reason":"OUTPUT JOURNEY: no grant",\
        "token":"'"$COWORK_DECLARE_TOKEN"'"}' >&2
        exit 0
        """, named: "stderrdeclarer")

        #expect(status.contains("state: succeeded"), "\(status.prefix(400))")
        #expect(!status.contains("state: blocked"))
    }

    @Test func `two runs that said wildly different things get the same verdict`() throws {
        // Changing or deleting every retained byte cannot change a verdict. The
        // pair is what makes that testable from outside: same exit status, same
        // backend shape, and nothing in common in what they said.
        let silent = try ending(of: "exit 0", named: "silent")
        let loud = try ending(of: """
        yes 'OUTPUT JOURNEY: an enormous amount to say' | head -c 3000000
        printf 'OUTPUT JOURNEY: \\377\\376 and some bytes that are not text\\n' >&2
        exit 0
        """, named: "loud")

        #expect(verdictLine(silent) == verdictLine(loud), """
        one run said nothing and the other said three megabytes including bytes that are not \
        text. the verdicts differ, so something read them: \
        \(verdictLine(silent) ?? "none") versus \(verdictLine(loud) ?? "none")
        """)
        #expect(verdictLine(silent) == "verdict: succeeded (exit_code_only)",
                "\(verdictLine(silent) ?? "none")")
    }

    @Test func `a failing run's verdict is the exit status, whatever it printed`() throws {
        // The same rule facing the other way: output that LOOKS like success
        // does not rescue a non-zero exit, just as output that looks like
        // failure does not spoil a zero one.
        let status = try ending(of: """
        printf 'OUTPUT JOURNEY: everything worked perfectly\\n'
        exit 4
        """, named: "liar")

        #expect(status.contains("state: failed"))
        #expect(status.contains("exit=4"), "the measurement, not what the worker said about it")
    }
}

/// The one line a verdict is rendered as, so two runs can be compared on it
/// rather than on a whole status that legitimately differs in every other field.
private func verdictLine(_ status: String) -> String? {
    status.split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init)
        .first { $0.hasPrefix("verdict: ") }
}
//: @use-case:end dispatch.output.output_bytes_can_never_become_a_verdict
