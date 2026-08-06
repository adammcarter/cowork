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
///                                    --- stdout --- the model's own words
/// ```
///
/// It needs a real endpoint because the claim is end to end: a relay that
/// composed the right request and a decoder that read the right reply can each
/// be right while nothing connects them. The stub is this suite's own — an
/// ephemeral port, one connection, torn down after — so the journey never
/// depends on a model server that happens to be running on this machine.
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
                                    replying: completionResponse(saying: Self.answer))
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
    }

    @Test func `the task travels as one chat request to the configured host`() throws {
        _ = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        let seen = endpoint.received
        #expect(seen.contains(Self.task), """
        the task did not reach the endpoint at all. What the stub saw: \(seen.prefix(600))
        """)
        #expect(seen.contains("POST /v1/chat/completions"), """
        the request did not address the OpenAI-compatible shape's own chat path, which is \
        what a row declaring no `chat_path` is given: \(seen.prefix(600))
        """)
        #expect(seen.components(separatedBy: "POST ").count == 2, """
        the endpoint saw more than one request. One request, one deadline — there is no retry \
        and no continuation in this build: \(seen.prefix(600))
        """)
    }

    @Test func `an endpoint dispatch is ordinary history like any other`() throws {
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        let listing = try listedPage(from: environment)
        let row = try #require(listing.row(ending.id), """
        an endpoint dispatch is not listed. Retention, quota and TTL apply to its transcript \
        unchanged — it is a sealed generation like any other: \(listing.raw.prefix(600))
        """)
        #expect(row.fields["backend-display"] == "omlx/qwen", """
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
    }
}
//: @use-case:end dispatch.endpoint.a_model_answers_and_the_reply_is_the_transcript
