//: @use-case:dispatch.output.a_caller_can_read_back_what_the_worker_said
import Foundation
import Testing

/// The journey for `dispatch.output.a_caller_can_read_back_what_the_worker_said`.
///
/// The defect behind the row: cowork captured a worker's output, turned it into
/// a verdict, and threw the text away. A caller learned WHETHER a job worked and
/// never what it produced — which, for an orchestrator that hired an agent to
/// write something, is the entire answer missing.
///
/// So the reading back is what is under test, and it is done from a SECOND
/// cowork process. A first process that still had the transcript in memory
/// would satisfy the row without the record having survived anything, and
/// surviving is the point: the caller comes back later.
///
/// The remaining claims are about what a status refuses to blur. A dispatch
/// that has not finished has no output rather than empty output; a truncated
/// answer is still a successful job; and the loss is stated before the content,
/// so a reader cannot take the tail for the whole answer without having been
/// told.
@Suite
struct ReadingBackWhatTheWorkerSaidJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a second cowork hands back what the first one's worker said`() throws {
        let environment = try stage.configured(
            stage.backend("speaker", running: try stage.script("speaker", """
            echo 'THE-ANSWER-THEY-CAME-FOR'
            echo 'THE-WARNING-THAT-CAME-WITH-IT' >&2
            """)))

        // Ended by closing the pipe rather than by a signal, so the first
        // process performs its whole departure and whatever it wrote is
        // finished being written before anything reads it.
        let first = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "answer, and warn", "backend": "speaker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        let id = identifier(first.replies[2])
        #expect(first.exitStatus == 0, "the first process left cleanly")

        let second = try ask([
            .initialize,
            .initialized,
            .call(id: 2, "dispatch_status", ["id": id]),
        ], environment: environment)
        let status = try #require(second[2]).text

        #expect(status.contains("THE-ANSWER-THEY-CAME-FOR"),
                "the status carries the answer, not merely the fact that there was one")
        #expect(spokenOnStdout(status).contains("THE-ANSWER-THEY-CAME-FOR"))
        #expect(status.contains("--- stderr ---"))
        #expect(status.contains("THE-WARNING-THAT-CAME-WITH-IT"),
                "and the two channels arrive labelled and apart")
        #expect(status.contains("output: complete"),
                "settlement is a fact that was established, not a placeholder")
        #expect(status.contains("containment: clean"),
                "the ending surveyed what the run left running, and the answer it earned is here")
    }

    @Test func `a dispatch that has not finished has no output rather than empty output`() throws {
        // Two different answers a caller acts on differently: one means the
        // worker said nothing, the other means it has not finished saying it.
        let environment = try stage.configured(
            stage.backend("slow", running: try stage.script("slow", """
            sleep 3
            echo 'ONLY-AT-THE-END'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "take your time", "backend": "slow",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)

        let status = try #require(replies[3]).text
        #expect(status.contains("state: running"))
        #expect(status.contains("output: pending"), "not complete, and not empty")
        #expect(!status.contains("--- stdout ---"),
                "an empty transcript would read as a worker that had nothing to say")
        #expect(!status.contains("ONLY-AT-THE-END"))
    }

    @Test func `a truncated answer states its loss first and is still a successful job`() throws {
        let environment = try stage.configured(
            stage.backend("verbose", running: try stage.script("verbose", """
            i=0
            while [ $i -lt 4000 ]; do printf '%s' 'A'; i=$((i+1)); done
            printf '%s' 'THE-TAIL-THAT-SURVIVED'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say more than can be kept", "backend": "verbose",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let status = try #require(replies[3]).text
        let loss = try #require(status.range(of: "output-dropped-bytes: "))
        let content = try #require(status.range(of: "--- stdout ---"))
        #expect(loss.lowerBound < content.lowerBound,
                "stated before the content, so the tail cannot be read as the whole answer")
        #expect(!status.contains("output-dropped-bytes: 0"))
        #expect(status.contains("verdict: succeeded"),
                "cowork does not rewrite a verdict because it could not retain everything")
        #expect(spokenOnStdout(status).contains("THE-TAIL-THAT-SURVIVED"))
    }
}
//: @use-case:end dispatch.output.a_caller_can_read_back_what_the_worker_said
