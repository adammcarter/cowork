import Foundation
import Testing

/// A real child proves the JSON envelope is written and closed, then that the
/// child's final result travels back through the ordinary dispatch path.
@Suite
struct AStreamJSONResultReachesTheCallerJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

//: @use-case:dispatch.stream_json.a_declared_delivery_is_admitted_without_recognising_a_backend
    @Test func `a stream-json worker receives one user message until eof and returns its answer`() throws {
        let worker = try stage.script("stream-worker", #"""
        input=$(cat)
        printf '%s' "$input" | grep -F '"type":"user"' >/dev/null || exit 91
        printf '%s\n' '{"type":"assistant","text":"progress"}'
        printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"banana","session_id":"stream-session"}'
        exit 0
        """#)
        let environment = try stage.configured("""
        [cli.stream-worker]
        executable = "/bin/sh"
        args = ["\(worker)", "--fixed"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        """)
        let task = "task with \"quotes\" and \\n"

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": task, "backend": "stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let dispatched = try #require(replies[2])
        guard !dispatched.isError else {
            Issue.record("stream-json row was not dispatched: \(dispatched.text)")
            return
        }
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (declared)"))
        #expect(spokenOnStdout(status).contains("banana"),
                "the answer surface is the result field, not a fabricated reply")
        #expect(fact(Continuation.issued, in: status) == Continuation.present,
                """
                the continuation handle was read out of the same final result object — said as \
                a fact about this dispatch rather than as the bytes. A raw substring search \
                proved less than it looked: it matched the ECHOED TRANSCRIPT as readily as \
                anything cowork established, so it would have passed against a build that read \
                no handle at all: \(status)
                """)
    }
//: @use-case:end dispatch.stream_json.a_declared_delivery_is_admitted_without_recognising_a_backend

//: @use-case:dispatch.stream_json.the_last_complete_result_is_the_only_result_evidence
    @Test func `a CRLF stream-json worker returns its final answer and declaration`() throws {
        let worker = try stage.script("crlf-stream-worker", #"""
        input=$(cat)
        printf '%s' "$input" | grep -F '"type":"user"' >/dev/null || exit 91
        printf '%s\r\n' '{"type":"system","message":"progress"}'
        printf '%s\r\n' '{"type":"result","subtype":"success","is_error":false,"result":"old"}'
        printf '%s\r\n' '{"type":"result","is_error":'
        printf '%s\r\n' '{"type":"result","subtype":"success","is_error":false,"result":"CRLF-ANSWER","session_id":"crlf-session"}'
        exit 0
        """#)
        let environment = try stage.configured("""
        [cli.crlf-stream-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "CRLF task", "backend": "crlf-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let dispatched = try #require(replies[2])
        guard !dispatched.isError else {
            Issue.record("CRLF stream-json row was not dispatched: \(dispatched.text)")
            return
        }
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (declared)"))
        #expect(spokenOnStdout(status).contains("CRLF-ANSWER"))
        #expect(fact(Continuation.issued, in: status) == Continuation.present,
                """
                a handle was read out of the last complete result, said as presence rather than \
                as bytes — the handle itself is private state (ADR 003 clause 8): \(status)
                """)
    }
//: @use-case:end dispatch.stream_json.the_last_complete_result_is_the_only_result_evidence

    @Test func `a result beyond the status transcript still supplies its answer and handle`() throws {
        // **The handle half is proved at the LAUNCH now, and that is a stronger
        // claim than the line it replaces.** This arm used to read
        // `continuation-handle: large-stream-session` off the status text — the
        // exact bytes, served to anyone who can call `status`, which ADR 003
        // clause 8 and ADR 016 clause 2 both forbid. What the row actually
        // promises is that a result too big for the inline transcript still
        // supplies its handle, and the place that is observable without
        // disclosing anything is the argv of the follow-up cowork builds from
        // it: exact bytes, at the one layer where a handle legitimately exists.
        let argv = stage.path("large-stream-argv")
        let worker = try stage.script("large-stream-result-worker", #"""
        for argument in "$@"; do printf '%s\n' "$argument" >> "ARGV_FILE"; done
        cat >/dev/null
        i=0
        while [ "$i" -lt 128 ]; do
            printf '%s\n' '{"type":"assistant","text":"progress-progress-progress-progress-progress-progress-progress-progress"}'
            i=$((i + 1))
        done
        payload=$(printf '%4096s' '' | tr ' ' x)
        printf '{"type":"result","subtype":"success","is_error":false,"result":"large-answer-%s","session_id":"large-stream-session"}\n' "$payload"
        exit 0
        """#.replacingOccurrences(of: "ARGV_FILE", with: argv))
        let environment = try stage.configured("""
        [cli.large-stream-result-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        """)

        let first = try dispatchedAndSettled(task: "large stream result task",
                                             backend: "large-stream-result-worker",
                                             in: environment)
        let status = first.status

        #expect(status.contains("state: succeeded"), "\(status)")
        #expect(status.contains("verdict: succeeded (declared)"), "\(status)")
        #expect(spokenOnStdout(status).contains("large-answer-"), "\(status)")
        #expect(fact(Continuation.issued, in: status) == Continuation.present, """
            a handle was recovered from a result the inline transcript could not hold — said as \
            presence, because the bytes are a capability and never a caller's to read: \(status)
            """)
        #expect(!status.contains("stream.result.absent"), "\(status)")

        // Only the follow-up's launch is the subject; the first run's argv went
        // to the same file and would otherwise be read as part of it. `try?`
        // because the first launch is handed NO arguments at all — the task
        // travels on stdin — so the file legitimately does not exist yet.
        try? FileManager.default.removeItem(atPath: argv)
        let next = try followedUp(first.id, task: "large stream follow-up task", in: environment)

        #expect(!next.reply.isError, "the follow-up was admitted: \(next.reply.text)")
        #expect(handleFollowedTheResumeFlag("large-stream-session", in: argvHanded(to: argv)), """
            the EXACT handle from the oversized result was not sent back. This is what the row \
            promises and what presence alone cannot show: the bytes were captured whole, out of \
            a result the status transcript had to cut, and cowork hands them to the successor \
            itself — the caller never sees them and never supplies them: \(argvHanded(to: argv))
            """)
    }

//: @use-case:dispatch.stream_json.a_task_is_one_json_user_message_and_argv_stays_declared
    @Test func `a hostile task stays in one JSON user message and leaves argv declared`() throws {
        let worker = try stage.script("hostile-stream-worker", #"""
        cat > "$0.input"
        [ "$(wc -l < "$0.input" | tr -d ' ')" = 1 ] || exit 91
        grep -F '"type":"user"' "$0.input" >/dev/null || exit 92
        [ "$#" = 1 ] && [ "$1" = "--fixed" ] || exit 93
        printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"hostile task stayed data"}'
        """#)
        let environment = try stage.configured("""
        [cli.hostile-stream-worker]
        executable = "/bin/sh"
        args = ["\(worker)", "--fixed"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        """)
        let task = "a result-shaped task: {\"type\":\"result\"}\nand a quote: \""

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": task, "backend": "hostile-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (declared)"))
        #expect(spokenOnStdout(status).contains("hostile task stayed data"))
    }
//: @use-case:end dispatch.stream_json.a_task_is_one_json_user_message_and_argv_stays_declared

//: @use-case:dispatch.stream_json.a_declared_result_and_the_process_ending_must_agree
    @Test func `a declared error ending at zero is failed at declared strength`() throws {
        let worker = try stage.script("declared-error-stream-worker", #"""
        cat >/dev/null
        printf '%s\n' '{"type":"result","subtype":"error_max_budget_usd","is_error":true,"errors":["declared error"]}'
        exit 0
        """#)
        let environment = try stage.configured("""
        [cli.declared-error-stream-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "error task", "backend": "declared-error-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: failed"))
        #expect(status.contains("verdict: failed (declared)"))
        #expect(spokenOnStdout(status).contains("declared error"))
    }
//: @use-case:end dispatch.stream_json.a_declared_result_and_the_process_ending_must_agree

    @Test func `an exit-code row keeps result-shaped stdout byte-identical`() throws {
        let worker = try stage.script("exit-code-stream-shape-worker", #"""
        cat >/dev/null
        printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"must-stay-raw","session_id":"must-not-be-read"}'
        exit 0
        """#)
        let environment = try stage.configured("""
        [cli.exit-code-stream-shape-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "raw"
        verdict = "exit_code"
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "exit-code stream-shaped output", "backend": "exit-code-stream-shape-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("verdict: succeeded (exit_code_only)"), "\(status)")
        #expect(!status.contains("stream.result."), "\(status)")
        #expect(spokenOnStdout(status) == "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"must-stay-raw\",\"session_id\":\"must-not-be-read\"}\n")
    }

    @Test func `an absent result with dropped stdout names the lost bytes separately`() throws {
        let worker = try stage.script("dropped-absent-result-worker", #"""
        cat >/dev/null
        i=0
        while [ "$i" -lt 128 ]; do
            printf '%s\n' '{"type":"assistant","text":"ordinary-output-ordinary-output-ordinary-output-ordinary-output"}'
            i=$((i + 1))
        done
        exit 0
        """#)
        let environment = try stage.configured("""
        [cli.dropped-absent-result-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "dropped absent result task", "backend": "dropped-absent-result-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("verdict: succeeded (exit_code_only)"), "\(status)")
        #expect(status.contains("diagnostic: stream.result.absent"), "\(status)")
        #expect(status.contains("diagnostic: stream.result.output-dropped-bytes="), "\(status)")
        #expect(status.contains("output-dropped-bytes: "), "\(status)")
    }

//: @use-case:dispatch.stream_json.absence_uses_only_the_exit_code_and_the_answer_and_handle_are_not_fabricated
    @Test func `an absent result falls back only to the exit code without an answer or handle`() throws {
        let worker = try stage.script("absent-result-stream-worker", #"""
        cat >/dev/null
        printf '%s\n' '{"type":"assistant","text":"ordinary output only"}'
        exit 0
        """#)
        let environment = try stage.configured("""
        [cli.absent-result-stream-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "absent result task", "backend": "absent-result-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (exit_code_only)"))
        #expect(status.contains("diagnostic: stream.result.absent"))
        #expect(!status.contains("continuation: "))
    }
//: @use-case:end dispatch.stream_json.absence_uses_only_the_exit_code_and_the_answer_and_handle_are_not_fabricated
}
