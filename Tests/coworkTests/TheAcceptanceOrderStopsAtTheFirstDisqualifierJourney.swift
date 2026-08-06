//: @use-case:dispatch.endpoint.a_response_is_judged_in_one_order_and_stops_at_the_first_disqualifier
import Foundation
import Testing

/// The journey for
/// `dispatch.endpoint.a_response_is_judged_in_one_order_and_stops_at_the_first_disqualifier`.
///
/// "HTTP 200 decides nothing" is not a rule. Written as prose it leaves an
/// implementation free to decode a valid-looking completion out of an HTTP 500
/// body and call it success, so the design writes an ORDER that stops at the
/// first thing that disqualifies a response:
///
/// ```
///   1  transport fault      → failed, and whatever DID arrive is kept
///   2  a redirect           → failed, refused. NEVER followed
///   3  status is not 200    → failed. not "outside 2xx": a completion-shaped
///                             202 means accepted for processing, and the body
///                             is NEVER decoded as a completion
///   4  not this dialect's   → failed, dialect violation
///      completion shape
///   5  not exactly one      → failed
///      choice
///   6  not a plain          → failed
///      assistant message
///   7  finish reason        → stop succeeded, everything else failed
/// ```
///
/// Every body below is a perfectly good completion carrying `finish_reason:
/// "stop"`. That is the whole design of the fixture: the ONLY thing that can
/// make these fail is the step that runs before the body is looked at, so a
/// build that decodes first and classifies afterwards reports every one of them
/// as a success.
@Suite
struct TheAcceptanceOrderStopsAtTheFirstDisqualifierJourney {
    private let stage: JourneyStage

    private static let task = "ORDER-TASK-3c71: name the smallest prime, and nothing else"
    private static let answer = "ORDER-ANSWER-3c71 two"

    init() throws {
        stage = try JourneyStage()
    }

    /// One dispatch against a stub that answers exactly `response`, and both
    /// halves of what it produced: what cowork said, and what the endpoint saw.
    private func ending(to response: String, named name: String)
        throws -> (status: String, seen: String)
    {
        let endpoint = try StubEndpoint(stage, named: name, replying: response)
        try endpoint.start()
        #expect(endpoint.isUp,
                "the stub never bound its port, so \(name) proves nothing: \(endpoint.trouble)")
        let environment = try stage.endpointConfigured(port: endpoint.port)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)
        let seen = endpoint.received
        endpoint.stop()
        return (ending.status, seen)
    }

    @Test func `a completion under an exact 200 is the only one that succeeds`() throws {
        // The arm every other test in this suite depends on. Without it a build
        // that fails EVERY response passes all of them, and the suite would be
        // proving that nothing works rather than that the order holds.
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: completionResponse(saying: Self.answer),
                                     named: "exactly-200")

        #expect(ending.seen.contains(Self.task),
                "the request never went out: \(ending.seen.prefix(400))")
        #expect(ending.status.contains("verdict: succeeded (finish_reason_only)"),
                "\(ending.status.prefix(600))")
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [(500, "Internal Server Error"), (502, "Bad Gateway"),
                      (401, "Unauthorized"), (404, "Not Found"), (429, "Too Many Requests")])
    func `a completion-shaped body inside an error status is never decoded`(
        response: (status: Int, reason: String)
    ) throws {
        let ending = try self.ending(
            to: completionResponse(saying: Self.answer, status: response.status,
                                   reason: response.reason),
            named: "status-\(response.status)")

        #expect(ending.seen.contains(Self.task), """
        the request never reached the endpoint, so nothing here is about a \(response.status) \
        at all: \(ending.seen.prefix(400))
        """)
        #expect(ending.status.contains("state: failed"), """
        a \(response.status) carrying a valid-looking completion did not fail. The status is \
        judged before the body, or an error body borrows a `choices` payload and becomes \
        success: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.http=\(response.status)"), """
        the status cowork actually saw is not in the record, so the caller cannot tell a \
        provider refusal from a gateway from a rate limit: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.finish=stop"), """
        the body was decoded as a completion anyway and its finish reason reached the record. \
        Step 3 says the body is retained and NEVER decoded: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }

    @Test(arguments: [(201, "Created"), (202, "Accepted"), (206, "Partial Content"),
                      (207, "Multi-Status")])
    func `a completion-shaped body inside another 2xx is not a completion`(
        response: (status: Int, reason: String)
    ) throws {
        // Round 2, finding 2. `202 Accepted` establishes acceptance FOR
        // PROCESSING, not completion of that processing — and this slice stores
        // no continuation handle, so there is nothing to come back to. 200 is
        // the only status this dialect declares for a completion.
        let ending = try self.ending(
            to: completionResponse(saying: "queued", status: response.status,
                                   reason: response.reason),
            named: "accepted-\(response.status)")

        #expect(ending.seen.contains(Self.task),
                "the request never went out: \(ending.seen.prefix(400))")
        #expect(ending.status.contains("state: failed"), """
        a \(response.status) became a completed dispatch. The rejection is "not 200", never \
        "outside 2xx": \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.http=\(response.status)"),
                "\(ending.status.prefix(600))")
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }

    @Test func `a truncated answer inside a 200 is failed, not success`() throws {
        // The spike's own finding: `finish_reason: "length"` arrived inside a
        // 200 carrying half an answer. Status said fine; the generation had been
        // cut off at the model's own ceiling.
        let ending = try self.ending(
            to: completionResponse(saying: "ORDER-HALF-3c71 the answer begins and then",
                                   finishing: "length"),
            named: "length")

        #expect(ending.status.contains("state: failed"), """
        a truncated generation was reported as a completed one. HTTP 200 decides nothing: \
        \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.finish=length"), """
        the finish reason is not recorded verbatim, so a caller cannot tell a truncation from \
        a filter from a refusal: \(ending.status.prefix(600))
        """)
        #expect(spokenOnStdout(ending.status).contains("ORDER-HALF-3c71"), """
        the half answer was thrown away. It is what the provider produced and what a caller \
        needs to see to decide whether to ask again: \(ending.status.prefix(600))
        """)
    }

    @Test(arguments: ["unknown_reason", "content_filter", "tool_calls", ""])
    func `a finish reason cowork does not know is failed and quoted verbatim`(
        finish: String
    ) throws {
        // Never guessed at. A reason this build has no rule for is a reason it
        // must not invent one for, and repeating it exactly is what lets a
        // caller act on a word cowork has never heard of.
        let ending = try self.ending(
            to: completionResponse(saying: Self.answer, finishing: finish),
            named: "finish-\(finish.isEmpty ? "empty" : finish)")

        #expect(ending.status.contains("state: failed"), """
        `finish_reason: "\(finish)"` was read as success. Only `stop` succeeds; anything else \
        failed, which is the weakest honest rule there is: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }

    @Test func `a redirect is refused where it stands and never followed`() throws {
        // Clause 10, and the reason it is a first-bite policy rather than a
        // same-authority rule: following one replays the request BODY — the
        // user's task — to a host the configuration never named.
        #expect(canaryIsAbsent)
        let elsewhere = try StubEndpoint(stage, named: "elsewhere",
                                         replying: completionResponse(saying: "REDIRECTED-3c71"))
        try elsewhere.start()
        #expect(elsewhere.isUp, "the redirect target never bound, so nothing was refused here")

        let moved = httpResponse(
            302, "Found", body: "",
            headers: ["Location: http://127.0.0.1:\(elsewhere.port)/v1/chat/completions"])
        let ending = try self.ending(to: moved, named: "redirecting")

        #expect(ending.seen.contains(Self.task),
                "the first request never went out: \(ending.seen.prefix(400))")
        #expect(ending.status.contains("state: failed"), """
        a redirect did not end the dispatch: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("redirect"), """
        the ending does not say a redirect was refused, so it is indistinguishable from any \
        other status cowork declined: \(ending.status.prefix(600))
        """)
        #expect(elsewhere.received.isEmpty, """
        the redirect was FOLLOWED and the task was replayed to a host the configuration never \
        named: \(elsewhere.received.prefix(400))
        """)
        #expect(!ending.status.contains("REDIRECTED-3c71"), """
        the redirect target's answer became this dispatch's transcript: \
        \(ending.status.prefix(600))
        """)
        elsewhere.stop()
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.a_response_is_judged_in_one_order_and_stops_at_the_first_disqualifier
