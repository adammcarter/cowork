//: @use-case:dispatch.stream_json.a_configured_extractor_runs_whatever_judges_the_ending
import Foundation
import Testing

/// The journey for
/// `dispatch.stream_json.a_configured_extractor_runs_whatever_judges_the_ending`.
///
/// **`output` and `verdict` answer two different questions and one of them is
/// currently unreachable.** `output = "stream_json_result"` says HOW THE ANSWER
/// IS READ out of what the worker printed; `verdict` says WHAT DECIDES WHETHER
/// THE WORK SUCCEEDED. A row is entitled to pick them independently — take the
/// answer out of the result frame, judge the ending by the exit status — and
/// nothing in the format says otherwise.
///
/// The extractor is gated on the wrong field. `Guardian.swift:1021` parses only
/// when `verdictRule == .declaredResult`, and `Registry.swift:1989`
/// (`retainedOutput`) then guards on `output == .streamJSONResult, let
/// streamResult`. So a row pairing `stream_json_result` with `exit_code` loads
/// clean, reports nothing unimplemented, runs, and keeps the raw protocol
/// frames — the configured extractor never runs and nothing says it did not.
///
/// **This is a KNOWN defect and not an inferred one.** The repository documents
/// it against itself: `examples/config.toml:46-59` names `Guardian.swift`, says
/// the parse "is gated on the verdict rule rather than on the declared output
/// shape", and prices the consequence — "a row pairing `stream_json_result` with
/// `verdict = "exit_code"` loads clean, reports nothing unimplemented, and keeps
/// the raw frames". Measured on the user's own machine the same day: the `cursor`
/// row in `~/.cowork/config.toml` is configured exactly that way and its answers
/// come back as JSONL frames.
///
/// **Silence is the defect, not the frames.** `Configuration.swift:908-913` is
/// this repository's own convention for a key it parses and does not act on:
/// `verdict = "stop_reason"` is admitted, runs, and is REPORTED as
/// `parsedButNotPerformed` so a reader knows. `output = "stream_json_result"` on
/// an `exit_code` row gets no such line, so a caller has no way at all to learn
/// the extractor they configured is not running.
///
/// **The second arm is the one that keeps the fix honest.** `verdict =
/// "declared_result"` NEEDS the parsed result to judge with — `Registry.swift`
/// feeds `streamResult` into the verdict at `:1949` and `:1957`. A fix that
/// REPLACED the gate rather than widening it would take the result away from a
/// `declared_result` row whose `output` is `raw`, and no test in this repository
/// would have caught it: every `declared_result` fixture in the suite also
/// declares `output = "stream_json_result"`. That arm is green today and is here
/// to stay green.
@Suite
struct AConfiguredExtractorRunsWhateverJudgesTheEndingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The answer the worker declares in its final result frame. Conspicuous, so
    /// a build that returned it by accident from somewhere else is visible.
    private static let answer = "EXTRACTOR-JOURNEY-ANSWER"

    /// A frame that is protocol and not answer. Its presence in the retained
    /// transcript is the defect made observable: the caller was handed the wire.
    private static let progressFrame = #"{"type":"assistant","text":"EXTRACTOR-JOURNEY-PROGRESS"}"#

    /// A worker speaking the stream-json protocol and ending as it is told to.
    ///
    /// It declares `is_error` explicitly so the two arms can disagree about the
    /// ending with the process exiting the same way — which is what separates
    /// "the answer was extracted" from "the ending was judged".
    private func worker(_ name: String, declaring isError: Bool, exiting code: Int) throws
        -> String
    {
        try stage.script(name, """
        cat >/dev/null
        printf '%s\\n' '\(Self.progressFrame)'
        printf '%s\\n' '{"type":"result","subtype":"success","is_error":\(isError),"result":"\(Self.answer)","session_id":"extractor-session"}'
        exit \(code)
        """)
    }

    // MARK: The extractor a row configured, on a row that judges by the exit code

    @Test func `a stream-json row judged by its exit code still has its answer extracted`()
        throws
    {
        #expect(canaryIsAbsent)
        let name = "extractor-exit-code"
        let script = try worker(name, declaring: false, exiting: 0)
        let environment = try stage.configured("""
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "exit_code"
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "EXTRACTOR JOURNEY: answer me", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let dispatched = try #require(replies[2])
        #expect(!dispatched.isError, """
        the row was refused rather than run, so nothing below is about the extractor: \
        \(dispatched.text)
        """)
        let settled = try #require(replies[3]).text

        // THE STAGING. The row really is judged by the exit code, which is the
        // whole point: this is not a `declared_result` row wearing a new name.
        #expect(fact("state", in: settled) == "succeeded",
                "the fixture must have run and ended cleanly: \(settled)")
        #expect(fact("verdict", in: settled) == "succeeded (exit_code_only)", """
        the verdict must come from the EXIT STATUS on this row. If it says `(declared)` the \
        fixture is judging by the result frame and this test is not about `exit_code` at all: \
        \(settled)
        """)

        // THE MEASUREMENT. `output` is the answer surface, and this row
        // configured an extractor for it.
        let shown = spokenOnStdout(settled)
        // The two halves are asserted TOGETHER because either alone is vacuous.
        // The raw frames contain the answer as a substring, so "the answer is
        // there" is satisfied by the whole wire; and "no frames" is satisfied by
        // an empty transcript. Only both at once say the extractor ran.
        #expect(shown.contains(Self.answer), """
        the configured extractor did not run. `output = "stream_json_result"` names the \
        reviewed extractor that lifts the `result` field out of the frames, and the answer \
        surface holds no answer: \(shown.prefix(600))
        """)
        let framing = [#""type":"assistant""#, #""type":"result""#]
            .filter { shown.contains($0) }
        #expect(framing.isEmpty, """
        the caller was handed the PROTOCOL rather than the answer — \(framing.joined(separator: " and ")) \
        \(framing.count == 1 ? "is" : "are") still in the retained transcript, so a substring \
        match on the answer above proves only that the wire went through unread. \
        `Guardian.swift:1021` parses only when `verdictRule == .declaredResult`, so this \
        row's declared `output` was never acted on and `Registry.swift:1989` fell through to \
        the raw bytes: \(shown.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: The half a widening fix must not take away

    /// GREEN ON ARRIVAL, and deliberately so.
    ///
    /// `verdict = "declared_result"` judges from the parsed result, so the parse
    /// must still happen for a row that declares it — whatever that row's
    /// `output` says. Every other `declared_result` fixture in this suite also
    /// declares `output = "stream_json_result"`, so a fix that moved the gate
    /// from the verdict rule to the output shape instead of widening it to both
    /// would pass the whole suite and silently stop judging these rows.
    ///
    /// The worker exits ZERO and declares `is_error: true`. Those two disagree on
    /// purpose: only a build that read the result frame can call this failed, and
    /// a build that fell back to the exit status calls it succeeded.
    @Test func `a declared-result row keeps its result even when its output is raw`() throws {
        #expect(canaryIsAbsent)
        let name = "extractor-declared-raw"
        let script = try worker(name, declaring: true, exiting: 0)
        let environment = try stage.configured("""
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)"]
        task_delivery = "stdin_json_stream_user"
        output = "raw"
        verdict = "declared_result"
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "EXTRACTOR JOURNEY: judge me by what I declared",
                          "backend": name, "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let settled = try #require(replies[3]).text
        #expect(fact("state", in: settled) == "failed", """
        the worker exited ZERO and declared `is_error: true`, and this row is judged by what \
        it declared. A build reading `succeeded` here has stopped parsing the result frame for \
        a `declared_result` row — which is what a fix that MOVED the gate from the verdict \
        rule to the output shape, rather than widening it to either, would do: \(settled)
        """)
        #expect(fact("verdict", in: settled) == "failed (declared)", """
        and the strength says WHICH witness was called. `exit_code_only` here means the result \
        frame was never read and the ending was taken off the process: \(settled)
        """)
        #expect(spokenOnStdout(settled).contains(Self.progressFrame), """
        `output = "raw"` keeps the transcript byte for byte, so the frames must still be there. \
        A build that extracted here has made `output` mean nothing: \
        \(spokenOnStdout(settled).prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.stream_json.a_configured_extractor_runs_whatever_judges_the_ending
