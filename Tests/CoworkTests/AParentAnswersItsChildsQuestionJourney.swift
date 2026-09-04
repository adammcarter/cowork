//: @use-case:worker.answer.a_worker_can_stop_and_ask_and_be_answered
import Foundation
import Testing

/// THE WHOLE LOOP, THROUGH THE REAL BINARY AND THE REAL CHILD SURFACE.
///
/// The worker here is not a script writing files behind cowork's back. It
/// speaks JSON-RPC to `cowork worker` over its own stdio, exactly as an agent's
/// MCP client does — so what is being driven is the shipped child server, the
/// shipped tools, and the shipped answer transport, not a fixture that happens
/// to agree with them.
///
/// ```
///   the worker      tell_parent ─────────────────► messages.jsonl
///                   ask_parent  ─────────────────► questions.jsonl
///                        │ BLOCKS HERE
///   the parent      dispatch_wait ◄─── released by the question, not the ceiling
///                   dispatch_status ─► the question, its number, how to answer
///                   dispatch_reply(answers_question:) ─► answers.jsonl
///                        │
///   the worker      ◄─── the answer, and it carries on with its context intact
/// ```
///
/// **The environment is an allow-list and the worker's paths are baked in.**
/// Measured while writing this: a worker script reading `$COWORK_STAGE` got an
/// empty string and wrote to `/child-replies.jsonl`, because nothing a test
/// exports reaches a child — which is `TheChildIsBornCleanJourney`'s whole
/// claim, working.
@Suite
struct AParentAnswersItsChildsQuestionJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that says one thing, then stops on a question and waits.
    ///
    /// It holds its own stdin open until the answer has come back, because the
    /// child server exits when its input ends — and a worker that closed the
    /// pipe would be killing the very call it is waiting on.
    private func askingWorker(_ question: String, askingAfter delay: String = "0") throws -> String {
        let binary = try coworkBinary().path
        return try stage.script("asker", """
        COWORK='\(binary)'
        replies='\(stage.path("child-replies.jsonl"))'
        seen='\(stage.path("answer-seen"))'
        rm -f "$replies" "$seen"; touch "$replies"
        echo 'WORKER-STARTED'
        {
          printf '%s\\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"journey","version":"1"}}}'
          printf '%s\\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
          printf '%s\\n' '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"tell_parent","arguments":{"level":"info","message":"starting the migration"}}}'
          sleep \(delay)
          printf '%s\\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"ask_parent","arguments":{"question":"\(question)"}}}'
          while [ ! -f "$seen" ]; do sleep 0.2; done
        } | "$COWORK" worker > "$replies" 2>/dev/null &
        tries=0
        while [ $tries -lt 900 ]; do
          if grep -q '"id":3,"jsonrpc":"2.0","result"' "$replies" 2>/dev/null; then break; fi
          tries=$((tries+1)); sleep 0.2
        done
        touch "$seen"; wait
        echo "WORKER-CONTINUED-WITH: $(grep '"id":3,"jsonrpc":"2.0","result"' "$replies")"
        exit 0
        """)
    }

    // MARK: The loop

    @Test func `a worker stops on a question, is answered, and carries on`() throws {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "prove ask_parent end to end",
                          "task": "migrate the database", "backend": "asker",
                          "workspace": NSNull()]) },
            // THE WAIT THAT USED TO DEADLOCK. A worker stopped on a question
            // is not terminal and its settlement is not pending — it is simply
            // `running` — so every rule before this slice slept here until the
            // ceiling ran out.
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 120]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": identifier(replies[2]), "message": "live, take a backup",
                                "answers_question": 1]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 60]) },
        ], environment: try stage.configured(
            stage.backend("asker", running: try askingWorker("staging or live?"))))

        let waited = try #require(replies[3]).text
        // IT WAS THE QUESTION THAT RELEASED IT, and cowork says which: a wait
        // that reached its ceiling renders `wait-expired-after`, and this one
        // must not.
        #expect(!waited.contains("wait-expired-after"), """
        A wait released by its own ceiling has learned nothing and says so. \
        \(waited)
        """)
        #expect(fact("state", in: waited) == "running",
                "nothing is invented: the worker holds its context. \(waited)")
        // What the worker said WITHOUT stopping, and what it stopped on. Both,
        // because they are different things and a reader acts on one of them.
        #expect(fact("worker-said", in: waited) == "1")
        #expect(fact("worker-message", in: waited) == "info: starting the migration")
        #expect(fact("worker-question", in: waited) == "staging or live?")
        #expect(fact("worker-question-id", in: waited) == "1")
        // AND NO DIRECTIVE TO GO BACK TO SLEEP. This is the deadlock at the one
        // place a model actually reads: a `next:` naming `dispatch_wait` here
        // tells a parent to wait for a child that is waiting for the parent.
        #expect(waited.split(separator: "\n").first?.hasPrefix("next: ") != true, """
        A live dispatch names `dispatch_wait` — unless its worker is waiting on \
        this caller, when nothing cowork can compose advances it. \(waited)
        """)
        #expect(fact("worker-question-answer-with", in: waited)?
            .contains("answers_question 1") == true, "and it says what to do instead")

        let answered = try #require(replies[4]).text
        #expect(fact("answer-delivery", in: answered) == "written")
        #expect(fact("in-answer-to-question", in: answered) == "1")

        let ending = try #require(replies[5]).text
        #expect(fact("state", in: ending) == "succeeded",
                "the worker carried on and finished. \(ending)")
        let said = spokenOnStdout(ending)
        #expect(said.contains("WORKER-CONTINUED-WITH:"), "\(said)")
        #expect(said.contains("live, take a backup"), """
        The blocked call returned the caller's own words to the worker. \(said)
        """)
        // The record of what it said outlives the run, which is the whole point
        // of the journal being somewhere the declaration channel is not.
        #expect(fact("worker-said", in: ending) == "1")
        // And the question is history: there is nobody left to answer.
        #expect(fact("worker-question", in: ending) == nil, "\(ending)")
    }

    // MARK: The harness gives up, and the person is still asked once

    @Test func `a call the harness abandoned is re-asked, and the person is asked once`() throws {
        // MEASURED CAPS, 2026-09-04: opencode abandons a silent tool call at
        // 60s, codex at 300s of wall clock with no cancellation signal at all,
        // and claude idles out at 30 minutes. In every one of them the agent's
        // natural next move is to call `ask_parent` again with the same words —
        // and a build that minted a second question would put the same decision
        // in front of the same person twice, while the answer they already gave
        // sat in a journal nothing was reading.
        let binary = try coworkBinary().path
        let replies = stage.path("child-replies.jsonl")
        let worker = try stage.script("reasker", """
        COWORK='\(binary)'
        replies='\(replies)'
        seen='\(stage.path("answer-seen"))'
        rm -f "$replies" "$seen"; touch "$replies"
        {
          printf '%s\\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"journey","version":"1"}}}'
          printf '%s\\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
          printf '%s\\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"ask_parent","arguments":{"question":"staging or live?"}}}'
          sleep 0.05
          printf '%s\\n' '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3,"reason":"harness tool timeout"}}'
          sleep 2
          printf '%s\\n' '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"ask_parent","arguments":{"question":"staging or live?"}}}'
          while [ ! -f "$seen" ]; do sleep 0.2; done
        } | "$COWORK" worker > "$replies" 2>/dev/null &
        tries=0
        while [ $tries -lt 900 ]; do
          if grep -q '"id":4,"jsonrpc":"2.0","result"' "$replies" 2>/dev/null; then break; fi
          tries=$((tries+1)); sleep 0.2
        done
        touch "$seen"; wait
        echo "RE-ASK-GOT: $(grep '"id":4,"jsonrpc":"2.0","result"' "$replies")"
        exit 0
        """)

        let conversation = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "an abandoned call", "task": "migrate", "backend": "reasker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 120]) },
            // Answered ONCE, after the first call has already been abandoned.
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": identifier(replies[2]), "message": "live",
                                "answers_question": 1]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 60]) },
            // ASKED ONCE. A second question would be waiting here, and the
            // status would be naming it.
            { replies in .call(id: 6, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: try stage.configured(stage.backend("reasker", running: worker)))

        #expect(fact("worker-question-id", in: try #require(conversation[3]).text) == "1")
        #expect(fact("answer-delivery", in: try #require(conversation[4]).text) == "written")

        let ending = try #require(conversation[5]).text
        #expect(fact("state", in: ending) == "succeeded", "\(ending)")
        // THE RE-ASK PICKED UP THE ANSWER, rather than waiting on a second
        // question nobody was ever shown.
        #expect(spokenOnStdout(ending).contains("RE-ASK-GOT:"), "\(spokenOnStdout(ending))")
        #expect(spokenOnStdout(ending).contains("live"), """
        The second call returned the answer written for the first. \
        \(spokenOnStdout(ending))
        """)
        // And nothing is outstanding: a build that minted a second question
        // would still be asking, with the worker already gone.
        let afterwards = try #require(conversation[6]).text
        #expect(fact("worker-question", in: afterwards) == nil, "\(afterwards)")
        // THE COUNT, off the journal itself, because it is the one place the
        // claim is unambiguous: one question was written, so one question was
        // ever put in front of the person.
        let journal = URL(fileURLWithPath: stage.path("dispatches"))
            .appendingPathComponent(identifier(conversation[2]))
            .appendingPathComponent("worker")
            .appendingPathComponent("questions.jsonl")
        let asked = try String(contentsOf: journal, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        #expect(asked.count == 1, "one question, asked once: \(asked)")
    }

    // MARK: Naming what is being answered

    @Test(arguments: [["expected_turn_id": 1, "answers_question": 1], [:]])
    func `a reply that names both things or neither is refused by name`(
        extra: [String: Int]
    ) throws {
        var reply: [String: Any] = ["message": "live"]
        for (key, value) in extra { reply[key] = value }

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "an ambiguous answer", "task": "migrate", "backend": "asker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 120]) },
            { replies in
                var arguments = reply
                arguments["id"] = identifier(replies[2])
                return .call(id: 4, "dispatch_reply", arguments)
            },
            // Answered properly afterwards, so the worker is released rather
            // than left blocking until the suite's own patience runs out.
            { replies in .call(id: 5, "dispatch_reply",
                               ["id": identifier(replies[2]), "message": "live",
                                "answers_question": 1]) },
        ], environment: try stage.configured(
            stage.backend("asker", running: try askingWorker("staging or live?"))))

        let refused = try #require(replies[4]).text
        #expect(refused.contains("answers exactly one thing"), """
        A reply naming both is telling cowork two things about one message, and \
        a reply naming neither has not said what it is answering. Neither may be \
        guessed at. \(refused)
        """)
        #expect(refused.contains(extra.isEmpty ? "Neither was named" : "Both were named"),
                "and which mistake it was: \(refused)")
    }

    @Test func `a reply naming a question nobody is waiting on is refused, not written`() throws {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a wrong number", "task": "migrate", "backend": "asker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 120]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": identifier(replies[2]), "message": "live",
                                "answers_question": 9]) },
            { replies in .call(id: 5, "dispatch_reply",
                               ["id": identifier(replies[2]), "message": "live",
                                "answers_question": 1]) },
        ], environment: try stage.configured(
            stage.backend("asker", running: try askingWorker("staging or live?"))))

        let refused = try #require(replies[4]).text
        // There is no absent, zero, wildcard or latest question. A delayed
        // answer that named the wrong one would release a worker holding the
        // answer to something else, and the worker would carry on with it.
        #expect(refused.contains("noSuchQuestion"), "\(refused)")
        #expect(refused.contains("waiting on question 1"), "\(refused)")
        // And the right one still works, which is what proves the refusal cost
        // the conversation nothing.
        #expect(fact("answer-delivery", in: try #require(replies[5]).text) == "written")
    }
}
//: @use-case:end worker.answer.a_worker_can_stop_and_ask_and_be_answered
