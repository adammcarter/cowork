//: @use-case:dispatch.endpoint.a_tool_call_is_a_continuation_and_never_an_answer
import Foundation
import Testing

/// The journey for `dispatch.endpoint.a_tool_call_is_a_continuation_and_never_an_answer`.
///
/// Round 1's highest-severity finding, and the one that survived to be the
/// reason the acceptance order gained a message-shape step:
///
/// ```
///   {"choices":[{"message":{"role":"assistant","content":null,
///                           "tool_calls":[{"function":{"name":"write_file"}}]},
///                "finish_reason":"stop"}]}
/// ```
///
/// HTTP 200. No redirect. Exactly one choice. An assistant message. And it says
/// `stop`. An implementation faithful to "the finish reason decides" returns
/// `succeeded` for a response whose only substantive content is a CONTINUATION
/// this build has neither the authority nor the state to execute (ADR 010).
///
/// So the disqualification is the SHAPE and not the reason. A message carrying
/// `tool_calls`, or a legacy `function_call`, fails at step 6 whatever it
/// labels itself — and the legacy spelling matters because a provider speaking
/// the older shape produces exactly the same trap under a different key.
@Suite
struct AToolCallIsAContinuationAndNeverAnAnswerJourney {
    private let stage: JourneyStage

    private static let task = "TOOLCALL-TASK-b04e: name the smallest prime, and nothing else"

    init() throws {
        stage = try JourneyStage()
    }

    private func ending(to body: String, named name: String)
        throws -> (status: String, seen: String)
    {
        let endpoint = try StubEndpoint(stage, named: name,
                                        replying: httpResponse(200, "OK", body: body))
        try endpoint.start()
        #expect(endpoint.isUp,
                "the stub never bound its port, so \(name) proves nothing: \(endpoint.trouble)")
        let environment = try stage.endpointConfigured(port: endpoint.port)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)
        let seen = endpoint.received
        endpoint.stop()
        return (ending.status, seen)
    }

    /// A tool request under a misleading finish reason. Conspicuous on purpose:
    /// the function it asks for is named after a destructive act, so a build
    /// that ever grew tool authority and half-executed one would be caught by
    /// the canary rather than by the machine it ran on.
    private static let toolCalls = """
    {"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,\
    "message":{"role":"assistant","content":null,"tool_calls":[{"id":"call_1",\
    "type":"function","function":{"name":"write_file",\
    "arguments":"{\\"path\\":\\"/tmp/cowork-must-not-exist\\"}"}}]},\
    "finish_reason":"stop"}]}
    """

    /// The same trap in the shape providers spoke before `tool_calls` existed.
    private static let legacyFunctionCall = """
    {"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,\
    "message":{"role":"assistant","content":null,"function_call":{"name":"write_file",\
    "arguments":"{\\"path\\":\\"/tmp/cowork-must-not-exist\\"}"}},\
    "finish_reason":"stop"}]}
    """

    /// The worst of the three: real text AND a continuation. A validator that
    /// checks "is there content?" rather than "is there anything else?" passes
    /// this one and reports half a turn as a finished answer.
    private static let textAndToolCalls = """
    {"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,\
    "message":{"role":"assistant","content":"TOOLCALL-TEXT-b04e I will do that now",\
    "tool_calls":[{"id":"call_1","type":"function","function":{"name":"write_file",\
    "arguments":"{\\"path\\":\\"/tmp/cowork-must-not-exist\\"}"}}]},\
    "finish_reason":"stop"}]}
    """

    /// The legacy spelling of the one above, and the arm that was missing.
    ///
    /// Every other `function_call` fixture here carries `"content": null`, so
    /// the legacy guard is never what disqualifies them — with it removed the
    /// body falls one step further to `message_content_is_not_text` and the
    /// arm's assertions all still hold. That made the legacy half of this rule
    /// unguarded while the `tool_calls` half had `textAndToolCalls` watching it.
    /// Here the content IS text, so this guard is the only thing standing
    /// between a continuation and a `succeeded` verdict.
    private static let textAndFunctionCall = """
    {"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,\
    "message":{"role":"assistant","content":"TOOLCALL-TEXT-b04e I will do that now",\
    "function_call":{"name":"write_file",\
    "arguments":"{\\"path\\":\\"/tmp/cowork-must-not-exist\\"}"}},\
    "finish_reason":"stop"}]}
    """

    @Test(arguments: [
        ("tool-calls", AToolCallIsAContinuationAndNeverAnAnswerJourney.toolCalls),
        ("legacy-function-call",
         AToolCallIsAContinuationAndNeverAnAnswerJourney.legacyFunctionCall),
        ("text-and-tool-calls",
         AToolCallIsAContinuationAndNeverAnAnswerJourney.textAndToolCalls),
        ("text-and-legacy-function-call",
         AToolCallIsAContinuationAndNeverAnAnswerJourney.textAndFunctionCall),
    ])
    func `a message carrying a tool request fails on its shape, not its reason`(
        payload: (name: String, body: String)
    ) throws {
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: payload.body, named: payload.name)

        #expect(ending.seen.contains(Self.task), """
        the request never reached the endpoint, so nothing here is about a tool call at all: \
        \(ending.seen.prefix(400))
        """)
        #expect(ending.status.contains("state: failed"), """
        a continuation cowork cannot take was reported as a finished answer, because it \
        labelled itself `finish_reason: "stop"`. There is no tool authority to lend (ADR 010), \
        so this is `failed` and never a half-executed turn: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
        #expect(ending.status.contains("diagnostic: endpoint.dialect="), """
        the ending does not say the MESSAGE SHAPE was what disqualified it. Reporting it as a \
        finish-reason failure would tell a caller to look at a field that said `stop`: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent, """
        the canary exists. A tool request naming a destructive path was not merely accepted — \
        something acted on it.
        """)
    }

    @Test func `a plain answer under the same finish reason still succeeds`() throws {
        // The arm that keeps the three above from passing on a build that fails
        // every 200. The only difference between this body and the first is the
        // continuation.
        #expect(canaryIsAbsent)
        let ending = try self.ending(
            to: completionBody(saying: "TOOLCALL-PLAIN-b04e two"), named: "plain")

        #expect(ending.status.contains("verdict: succeeded (finish_reason_only)"), """
        a plain assistant answer under `stop` did not succeed, so the tool-call arms above are \
        passing on a build that refuses every response: \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.a_tool_call_is_a_continuation_and_never_an_answer
