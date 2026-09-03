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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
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

    /// The MISSPELLING half of this row, asked where the row's promise lives:
    /// at the built product, of a user who typed the name wrong.
    ///
    /// `ConfigurationTests` already proves the reader throws
    /// `unknownTaskDelivery`, and that is a weaker and different claim in two
    /// ways. It runs the reader rather than the product, and its fixture has no
    /// `{task}` anywhere in `args` — so a build whose raw-value lookup fell
    /// through to `argv` would still be refused there, by the `noTaskToken`
    /// guard, for a reason that has nothing to do with the delivery name.
    ///
    /// This fixture is one a fall-through would happily admit: `{task}` really
    /// is in the argv, so the only thing standing between the misspelling and a
    /// running worker is the closed-schema lookup itself. And the two questions
    /// asked are the two a user can observe — was cowork served at all, and did
    /// their agent run — because "nothing anywhere says the name was not
    /// understood" is exactly what a silent admission looks like from outside.
    @Test(arguments: [("stdin_json_stream_user", true), ("stdin_json_stream_usr", false)])
    func `a delivery name cowork does not know stops it serving and reaches no worker`(
        spelling: String, admitted: Bool
    ) throws {
        #expect(canaryIsAbsent)
        let ran = stage.path("delivery-worker-ran")
        let worker = try stage.script("delivery-spelling-worker", #"""
        printf 'launched\n' > "RAN_FILE"
        cat >/dev/null
        printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"delivery answer"}'
        exit 0
        """#.replacingOccurrences(of: "RAN_FILE", with: ran))
        let environment = try stage.configured("""
        [cli.delivery-spelling-worker]
        executable = "/bin/sh"
        args = ["\(worker)", "{task}"]
        task_delivery = "\(spelling)"
        output = "stream_json_result"
        verdict = "declared_result"
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "delivery spelling task",
                          "backend": "delivery-spelling-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(canaryIsAbsent)
        #expect((replies[1] != nil) == admitted, """
            a handshake answered means the file loaded and cowork began serving on top of it, \
            and `task_delivery = \(spelling)` had to \(admitted ? "be admitted" : "refuse") — \
            a name in neither the built set nor the not-yet-built set stops cowork serving \
            anything at all: \(replies[1] ?? [:])
            """)
        #expect(FileManager.default.fileExists(atPath: ran) == admitted, """
            whether the user's own agent was launched. A delivery name in neither the built set \
            nor the not-yet-built set is a misspelling; a build that fell through to a default \
            would substitute the task into this row's `{task}` argument, run the worker with no \
            JSON envelope on stdin at all, and say nothing about the name it did not understand.
            """)

        guard admitted else { return }
        let status = try #require(replies[3]).text
        #expect(status.contains("verdict: succeeded (declared)"), "\(status)")
        #expect(spokenOnStdout(status).contains("delivery answer"), """
            the correctly spelled arm is a WORKING row — it dispatched, ran, and returned its \
            answer — so the refusal in the arm beside it is about the spelling and about \
            nothing else this fixture does: \(status)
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "CRLF task", "backend": "crlf-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "hostile-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (declared)"))
        #expect(spokenOnStdout(status).contains("hostile task stayed data"))

        // THE ENVELOPE ITSELF, and not a grep for one literal inside it. The
        // worker's `grep -F '"type":"user"'` above reads the OUTER type, which
        // is a separate literal from the inner `role` — so a build that handed
        // the task to the worker as its own prior ASSISTANT turn satisfied
        // every assertion this journey used to make. A real stream-json agent
        // reading that envelope sees an empty user turn and a statement it
        // never made, and answers a conversation nobody started.
        //
        // Parsed rather than substring-matched: key order in an encoded object
        // is not a promise anybody made, and a journey that pinned one would
        // fail a correct build for a reason about Foundation.
        let recorded = try #require(FileManager.default.contents(atPath: worker + ".input"),
                                    "the worker recorded nothing at all on its stdin")
        let lines = String(decoding: recorded, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 2 && lines.last == "", """
            exactly one JSON object, newline-terminated, and nothing after it: \(lines)
            """)
        let parsed = try JSONSerialization.jsonObject(with: Data(lines[0].utf8))
        let envelope = try #require(parsed as? [String: Any],
                                    "the stdin bytes are one JSON object: \(lines[0])")
        #expect(envelope["type"] as? String == "user", "\(envelope)")
        let message = try #require(envelope["message"] as? [String: Any],
                                   "the envelope carries a message object: \(envelope)")
        #expect(message["role"] as? String == "user", """
            the INNER role is what says whose turn this is, and it is the half a worker's own \
            transcript parser reads. A task is what the caller is asking the worker to do, \
            never something the worker is told it already said: \(message)
            """)
        #expect(message["content"] as? String == task, """
            the task travels as one content string, byte for byte, quotes and newline and \
            backslashes and all — so the assertion above is about a message that really did \
            carry this task rather than about an empty envelope: \(message)
            """)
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "error task", "backend": "declared-error-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "exit-code stream-shaped output", "backend": "exit-code-stream-shape-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "dropped absent result task", "backend": "dropped-absent-result-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("verdict: succeeded (exit_code_only)"), "\(status)")
        #expect(status.contains("diagnostic: stream.result.absent"), "\(status)")
        #expect(status.contains("diagnostic: stream.result.output-dropped-bytes="), "\(status)")
        #expect(status.contains("output-dropped-bytes: "), "\(status)")
    }

//: @use-case:dispatch.stream_json.absence_uses_only_the_exit_code_and_the_answer_and_handle_are_not_fabricated
    /// Absence, and the presence beside it that is what makes an absence mean
    /// anything.
    ///
    /// **The line this replaces could not fail.** It read
    /// `!status.contains("continuation: ")`, and the key the product renders is
    /// `continuation-handle:` — a different key, and one only ever written on a
    /// FOLLOW-UP, where an attempt exists to have a verdict about. Against a
    /// first dispatch it was true for every build there has ever been,
    /// including one that fabricated a handle out of thin air.
    ///
    /// So the question is now put to the key cowork actually writes, through
    /// the same cut every other fact in these journeys goes through — a worker
    /// echoing `continuation-handle: present` on its own stdout cannot forge
    /// one. And it is put TWICE, against two workers under one identical row:
    /// without the arm that DOES return a handle, a build that stopped issuing
    /// handles at all would read as this row being kept.
    @Test(arguments: [
        ("a worker that declared no result at all",
         #"{"type":"assistant","text":"ordinary output only"}"#, false),
        ("a worker whose result carried the field",
         #"{"type":"result","subtype":"success","is_error":false,"result":"an answer","session_id":"present-session"}"#,
         true),
    ])
    func `an absent result falls back only to the exit code without an answer or handle`(
        shape: String, finalLine: String, issuedAHandle: Bool
    ) throws {
        #expect(canaryIsAbsent)
        let worker = try stage.script("absent-result-stream-worker", """
        cat >/dev/null
        printf '%s\\n' 'FINAL_LINE'
        exit 0
        """.replacingOccurrences(of: "FINAL_LINE", with: finalLine))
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "absent result task", "backend": "absent-result-stream-worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"), "\(shape): \(status)")
        #expect(status.contains(issuedAHandle ? "verdict: succeeded (declared)"
                                              : "verdict: succeeded (exit_code_only)"), """
            with no result object the ending is all there is, and its strength says so; with \
            one, the declaration is what decides (\(shape)): \(status)
            """)
        #expect(status.contains("diagnostic: stream.result.absent") == !issuedAHandle, """
            the absence is NAMED rather than left to be inferred from a missing answer \
            (\(shape)): \(status)
            """)
        #expect(coworkStates(Continuation.issued, in: status) == issuedAHandle, """
            a handle exists exactly when the worker's own result carried one. Nothing is \
            fabricated for a run that issued none, and — the half an absence assertion cannot \
            prove alone — the key IS one this build writes when there is something to write \
            (\(shape)): \(status)
            """)
        #expect(canaryIsAbsent)
    }

    /// A worker that declares an outcome and returns no text at all.
    ///
    /// **The arm no fixture in this suite reached.** Every other stream worker
    /// here emits either a `result` field or a non-empty `errors` list, so the
    /// branch deciding what the answer surface says when there is NOTHING to
    /// say was unmeasured by the very suite that owns the "not fabricated"
    /// promise. What must never appear there is the protocol's own vocabulary:
    /// `success`, `error_max_budget_usd` and their kind are words about the
    /// transport, and a caller reading one as the worker's reply has been
    /// handed a machine token dressed as an answer.
    ///
    /// Whole-transcript equality rather than a `contains` — the claim is that
    /// nothing was put in the answer's place, and only exactness can say that.
    @Test(arguments: [
        ("neither field present",
         #"{"type":"result","subtype":"success","is_error":false,"session_id":"quiet-session"}"#),
        ("an errors list that is empty",
         #"{"type":"result","subtype":"success","is_error":false,"errors":[],"session_id":"quiet-session"}"#),
    ])
    func `a declared outcome with nothing to say puts no protocol word in the answer`(
        shape: String, finalObject: String
    ) throws {
        #expect(canaryIsAbsent)
        let worker = try stage.script("quiet-result-stream-worker", """
        cat >/dev/null
        printf '%s\\n' 'FINAL_OBJECT'
        exit 0
        """.replacingOccurrences(of: "FINAL_OBJECT", with: finalObject))
        let environment = try stage.configured("""
        [cli.quiet-result-stream-worker]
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "quiet result task", "backend": "quiet-result-stream-worker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(status.contains("state: succeeded"), "\(shape): \(status)")
        #expect(status.contains("verdict: succeeded (declared)"), """
            the object really was VERIFIED as a result — without that the extraction arm under \
            test is never reached and the transcript below would be the raw stream, so this \
            assertion is what stops the fixture proving nothing (\(shape)): \(status)
            """)
        #expect(fact(Continuation.issued, in: status) == Continuation.present, """
            the same object carried the handle, so the answer surface being empty is a fact \
            about the ANSWER and not about a result cowork failed to read (\(shape)): \(status)
            """)
        #expect(framesEchoed(status) == [#"{"session_id":"quiet-session"}"#], """
            everything the caller is shown as stdout, exactly. A worker that declared an \
            outcome and returned no text returned NO TEXT: the handle line rides beside the \
            answer and there is no answer, and the subtype is the protocol talking about \
            itself rather than the worker replying (\(shape)): \(status)
            """)
        #expect(canaryIsAbsent)
    }

    /// Two objects in one transcript name the field, and only the later one is
    /// the run's.
    ///
    /// **The condition that makes the ordering falsifiable at this layer at
    /// all.** For a `stream_json_result` row the retained transcript is the
    /// answer plus ONE synthesised line naming the configured field, so first
    /// and last are the same object by construction and every ordering reads
    /// alike. Here the worker's own ANSWER is a line that parses as an object
    /// carrying `session_id` — a shape a caller can put in a task and a worker
    /// can echo straight back — so the transcript genuinely carries two, and
    /// the run's own handle is the later of them.
    ///
    /// **Asserted at the follow-up's argv, because nothing nearer can see it.**
    /// `status` says `present` for either handle. So does the witness: cowork
    /// compares whatever it SENT against whatever came back, and this worker
    /// echoes its own transcript either way, so a build reading the first
    /// object would report `continued` about a conversation the answer text
    /// named. The bytes are legitimately visible in exactly one place — the
    /// command line of the successor cowork builds — and that is where the
    /// question is put.
    @Test func `an answer that reads as a handle never displaces the run's own`() throws {
        #expect(canaryIsAbsent)
        let argv = stage.path("forging-answer-argv")
        let worker = try stage.script("forging-answer-stream-worker", #"""
        for argument in "$@"; do printf '%s\n' "$argument" >> "ARGV_FILE"; done
        cat >/dev/null
        printf '%s\n' '{"type":"assistant","text":"progress"}'
        printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"{\"session_id\":\"decoy-session\"}","session_id":"real-session"}'
        exit 0
        """#.replacingOccurrences(of: "ARGV_FILE", with: argv))
        let environment = try stage.configured("""
        [cli.forging-answer-stream-worker]
        executable = "/bin/sh"
        args = ["\(worker)"]
        task_delivery = "stdin_json_stream_user"
        output = "stream_json_result"
        verdict = "declared_result"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        """)

        let first = try dispatchedAndSettled(task: "forged handle task",
                                             backend: "forging-answer-stream-worker",
                                             in: environment)
        let status = first.status

        #expect(status.contains("verdict: succeeded (declared)"), "\(status)")
        #expect(framesEchoed(status) == [#"{"session_id":"decoy-session"}"#,
                                         #"{"session_id":"real-session"}"#], """
            the transcript the handle is read out of really does carry TWO objects naming the \
            field. Without that this test could not falsify any ordering at all — the answer \
            and the synthesised line would be one object, and first and last would be the same \
            bytes: \(status)
            """)
        #expect(fact(Continuation.issued, in: status) == Continuation.present, "\(status)")

        // Only the follow-up's launch is the subject. The first launch is handed
        // no arguments at all — the task travels on stdin — so the file
        // legitimately may not exist yet, hence `try?`.
        try? FileManager.default.removeItem(atPath: argv)
        let next = try followedUp(first.id, task: "forged handle follow-up", in: environment)
        let handed = argvHanded(to: argv)

        #expect(!next.reply.isError, "the follow-up was admitted: \(next.reply.text)")
        #expect(handleFollowedTheResumeFlag("real-session", in: handed), """
            the handle sent back is the one the LAST object naming the field carried — the \
            object describing the finished run, which is the whole reason the read is \
            last-wins: \(handed)
            """)
        #expect(!handleWasSent("decoy-session", to: argv), """
            a handle taken from the worker's own ANSWER was launched against. Reading the first \
            object rather than the last hands the successor a handle the run superseded, and no \
            surface a caller can read would show it: presence is `present` either way and the \
            witness agrees with itself, so the resume simply goes to the wrong conversation: \
            \(handed)
            """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.stream_json.absence_uses_only_the_exit_code_and_the_answer_and_handle_are_not_fabricated
}
