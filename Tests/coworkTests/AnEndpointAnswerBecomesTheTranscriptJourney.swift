//: @use-case:dispatch.endpoint.a_model_answers_and_the_reply_is_the_transcript
import Foundation
import Testing

/// The journey for `dispatch.endpoint.a_model_answers_and_the_reply_is_the_transcript`.
///
/// `dispatch` to a backend named `provider/model` sends the task as ONE chat
/// request to the provider's configured base URL and records the reply as the
/// dispatch's transcript. No local process is spawned; there is nothing to
/// spawn.
///
/// ```
///   what came back                   what a caller reads
///   ───────────────────────────────  ──────────────────────────────────────
///   HTTP 200                         state: succeeded
///   one plain assistant message      verdict: succeeded (finish_reason_only)
///   finish_reason "stop"             diagnostic: endpoint.finish=stop
///                                    containment: unchecked
///                                    --- stdout --- the model's own words
/// ```
///
/// And, in the other direction, **what cowork SENDS is a rule and not an
/// implementation detail**. Coverage review found that nothing pinned it: a
/// relay posting `{"prompt": "<task>", "model": "omlx/qwen", "stream": true}`
/// satisfied every test written here and would 400 against every real provider.
/// So this suite is where the request itself is pinned, whole and in one place:
///
/// ```
///   POST <base_url>/v1/chat/completions   the dialect's own path
///   Authorization: Bearer <credential>    ONLY when the provider declares one
///   {"model": "<model>",                  the MODEL ALONE. never provider/model
///    "messages": [{"role": "user",
///                  "content": "<task>"}]} the task, once, verbatim
///   no streaming                          the request must not ask for what
///                                         this build cannot read
///   exactly one request                   a second would put the user's task
///                                         on the wire twice
/// ```
///
/// It needs a real endpoint because the claim is end to end: a relay that
/// composed the right request and a decoder that read the right reply can each
/// be right while nothing connects them. The stub is this suite's own — an
/// ephemeral port, torn down after — so the journey never depends on a model
/// server that happens to be running on this machine.
///
/// It serves up to three connections rather than one, and that is what makes
/// "exactly one request" an assertion that can fail. `nc -l` serves one
/// connection and exits, so a retry would be met by a refused connection and
/// never reach the log at all — the count could not exceed one however many
/// times cowork asked.
@Suite
struct AnEndpointAnswerBecomesTheTranscriptJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint
    private let environment: [String: String]

    /// Conspicuous and inert on both ends. The task is a question, never a
    /// command, and the answer is a token nothing else on this machine emits —
    /// so a transcript carrying it came from this endpoint and from nowhere
    /// else.
    private static let task = "ENDPOINT-TASK-8f2a: name the smallest prime, and nothing else"
    private static let answer = "ENDPOINT-ANSWER-8f2a two"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "answering",
                                    replying: completionResponse(saying: Self.answer),
                                    servingUpTo: 3)
        try endpoint.start()
        environment = try stage.endpointConfigured(port: endpoint.port)
    }

    @Test func `a model's reply is the dispatch's own transcript`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        #expect(ending.status.contains("state: succeeded"), """
        a 200 carrying one plain assistant message and `finish_reason: stop` did not end \
        succeeded. What came back: \(ending.status.prefix(600))
        """)
        #expect(spokenOnStdout(ending.status).contains(Self.answer), """
        the model's own words are not the transcript. The reply IS what this dispatch \
        produced — there is no other output anywhere in an endpoint dispatch: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the ending is worth exactly one finish reason and says so`() throws {
        #expect(canaryIsAbsent)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        #expect(ending.status.contains("verdict: succeeded (finish_reason_only)"), """
        the strength does not name the channel the evidence came from. `stop` says generation \
        ended normally, not that the task was done, and the hedge lives in the strength \
        exactly as it does for a CLI exit status: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.finish=stop"), """
        the finish reason the provider actually emitted is not in the record. What the ending \
        WAS lives in the diagnostics, which is where this repo already puts observations: \
        \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("(exit_code_only)"), """
        an endpoint ending is wearing the CLI's word. There is no exit status anywhere in an \
        HTTP reply: \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `nobody looked for a process, because there was never one to look for`() throws {
        // `containment: unchecked` — and it is exactly right rather than a
        // shrug. There is no local process to contain, so nothing was
        // established and the record says nothing was established. It is also
        // the only line in any answer that would back the row's claim that no
        // local process was spawned: `pending` would leave a caller waiting for
        // a containment answer that is never coming, and `fault` would ask them
        // to go looking for a worker that never existed.
        #expect(canaryIsAbsent)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        #expect(ending.status.contains("containment: unchecked"), """
        an endpoint dispatch does not report that nobody looked for a surviving process. \
        `pending` means nobody has finished with it yet and a caller waits on it; `fault` asks \
        a caller to go hunting for a worker that was never spawned: \
        \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("containment: fault"), """
        an endpoint dispatch reports a containment FAULT, which asks a caller to act on a \
        worker that may still be running. There is no process anywhere in this dispatch: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the request addresses the dialect's own path and asks for no streaming`() throws {
        #expect(canaryIsAbsent)
        _ = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        let sent = endpoint.request
        #expect(sent.raw.contains(Self.task), """
        the task did not reach the endpoint at all. What the stub saw: \(sent.summary)
        """)
        #expect(sent.requestLine == "POST /v1/chat/completions HTTP/1.1", """
        the request did not address the OpenAI-compatible shape's own chat path as a POST, \
        which is what a row declaring no `chat_path` is given. Every real provider answers \
        400 to anything else: \(sent.summary)
        """)
        #expect(sent.count == 1, """
        the endpoint saw \(sent.count) requests. One request, one deadline — there is no retry \
        and no continuation in this build, and a second attempt puts the user's task on the \
        wire twice: \(sent.summary)
        """)
        #expect(sent["Authorization"] == nil, """
        an Authorization header travelled for a provider that declares no credential. A row \
        needing none must send none — a header cowork invented is a header a provider may \
        reject, and an empty bearer is a credential claim cowork cannot make: \(sent.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the body names the model alone and carries the task once, verbatim`() throws {
        // The half a `contains(task)` guard cannot see. A relay posting
        // `{"prompt": "<task>", "model": "omlx/qwen", "stream": true}` puts the
        // task on the wire and would pass every check written before this one —
        // and 400 against every OpenAI-compatible server there is.
        #expect(canaryIsAbsent)
        _ = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        let sent = endpoint.request
        let body = try #require(sent.json, """
        the request body is not JSON at all, so nothing below can be about its shape: \
        \(sent.summary)
        """)

        #expect(body["model"] as? String == "qwen", """
        the model is named `\(body["model"] as? String ?? "absent")`. The provider is the HOST \
        and never part of the name the model knows itself by — `omlx/qwen` is cowork's own \
        addressing scheme and means nothing to the server it is sent to: \(sent.summary)
        """)

        let messages = try #require(body["messages"] as? [[String: Any]], """
        the request carries no `messages` array. This is the chat completions dialect; a \
        `prompt` field is the legacy completions one and a different endpoint: \(sent.summary)
        """)
        #expect(messages.count == 1, """
        the task travelled as \(messages.count) messages. One question, one user message — \
        anything cowork adds is cowork putting words in the caller's mouth: \(sent.summary)
        """)
        let only = try #require(messages.first)
        #expect(only["role"] as? String == "user", """
        the task was not sent as the USER's turn: \(sent.summary)
        """)
        #expect(only["content"] as? String == Self.task, """
        the task did not travel verbatim. It is the caller's own text and cowork neither \
        wraps it, prefixes it nor summarises it: \(sent.summary)
        """)

        #expect(body["stream"] as? Bool != true, """
        the request asked for a streamed response. Clause 7 is out of this bite, and a request \
        that asks for what this build cannot read gets a body it cannot decode: \(sent.summary)
        """)
        #expect(!(sent["Accept"] ?? "").contains("text/event-stream"), """
        the request advertised that it would accept a server-sent event stream: \(sent.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an endpoint dispatch is ordinary history like any other`() throws {
        #expect(canaryIsAbsent)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        let listing = try listedPage(from: environment)
        let row = try #require(listing.row(ending.id), """
        an endpoint dispatch is not listed. Retention, quota and TTL apply to its transcript \
        unchanged — it is a sealed generation like any other: \(listing.raw.prefix(600))
        """)
        // `display`, not `fields`, and every other listing journey does the same.
        // `list` frames every caller-supplied display value in one renderer-owned
        // FSI…PDI pair, so the raw field is `⁨omlx/qwen⁩` for a model exactly as it
        // is for a CLI row — this assertion could not have passed for either.
        // `display` strips the frame the renderer owns and leaves the value the
        // caller named.
        #expect(row.display("backend") == "omlx/qwen", """
        the row does not name the model the work was given to: \(listing.raw.prefix(600))
        """)
        #expect(row.fields["verdict"] == "succeeded (finish_reason_only)",
                "\(listing.raw.prefix(600))")

        let page = try outputPage(from: environment, id: ending.id, source: "stdout")
        #expect(page.state == "available", """
        `output` has no sealed generation for an endpoint dispatch, so the reply cannot be \
        paged back the way every other transcript can: \(page.summary)
        """)
        let bytes = try #require(page.bytes, "\(page.summary)")
        #expect(String(decoding: bytes, as: UTF8.self).contains(Self.answer),
                "\(page.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `a body that ended normally is an eof and its transcript is complete`() throws {
        // `CaptureEnding` needed no inventing: an HTTP body that ended normally
        // is `eof` — the channel ended and nothing follows — and only after an
        // `eof` may a page call its suffix `complete`. Neither word appears
        // anywhere in the golden path's assertions otherwise, and a build that
        // sealed every endpoint transcript as a cutoff would tell every caller
        // their answer might be missing its end.
        #expect(canaryIsAbsent)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        let page = try outputPage(from: environment, id: ending.id, source: "stdout")
        #expect(page.end == "eof", """
        the reply's channel is not recorded as having ended normally. The response body ran to \
        its end and nothing follows it, which is precisely what `eof` says: \(page.summary)
        """)
        #expect(page.suffix == "complete", """
        a whole, uninterrupted answer is not marked complete, so a caller reading it cannot \
        tell it from one cut short: \(page.summary)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.a_model_answers_and_the_reply_is_the_transcript
