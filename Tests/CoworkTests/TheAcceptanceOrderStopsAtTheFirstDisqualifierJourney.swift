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
/// Steps 1, 2, 4, 5 and 6 have suites of their own; this one owns step 3 and
/// step 7. Nearly every body below is a perfectly good completion carrying
/// `finish_reason: "stop"`, which is the whole design of the fixture: the ONLY
/// thing that can make these fail is the step that runs before the body is
/// looked at, so a build that decodes first and classifies afterwards reports
/// every one of them as a success.
///
/// The one exception earns its place the other way round. Every valid-bodied
/// arm is still passed by a build that decodes FIRST and classifies afterwards
/// — it reaches the same verdict by the wrong route and nothing observable
/// disagrees. So one arm answers an error status with a body no decoder can
/// read: the wrong route then complains about the SHAPE, and the complaint is
/// visible.
@Suite
struct TheAcceptanceOrderStopsAtTheFirstDisqualifierJourney {
    private let stage: JourneyStage

    private static let task = "ORDER-TASK-3c71: name the smallest prime, and nothing else"
    private static let answer = "ORDER-ANSWER-3c71 two"

    /// A body that is not this dialect's shape and is not JSON either — what a
    /// gateway in front of a provider actually returns when the provider is
    /// down. Nothing can decode it, so a build that opens it before judging the
    /// status is caught saying so.
    private static let garbage = "ORDER-GARBAGE-3c71 <html><body>502 upstream</body></html>"

    /// The provider's own account of why it refused, in the shape every
    /// OpenAI-compatible server sends it.
    private static let providerComplaint = """
    {"error":{"message":"ORDER-PROVIDER-SAID-3c71 the model is not loaded",\
    "type":"server_error","code":"model_unavailable"}}
    """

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
        #expect(!ending.status.contains("endpoint.finish"), """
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
        #expect(!ending.status.contains("endpoint.finish"), """
        the body was decoded as a completion anyway and its finish reason reached the record. \
        The 5xx arms have always guarded this and the 2xx arms did not — which is the wrong way \
        round, because a completion-shaped 202 is the response most likely to be waved through: \
        \(ending.status.prefix(600))
        """)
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

    @Test(arguments: ["unknown_reason", "content_filter", "function_call"])
    func `a finish reason cowork does not know is failed and quoted verbatim`(
        finish: String
    ) throws {
        // Never guessed at. A reason this build has no rule for is a reason it
        // must not invent one for, and repeating it EXACTLY is what lets a
        // caller act on a word cowork has never heard of — `content_filter`
        // means write a different prompt, `length` means ask for less, and a
        // build that mapped both to "failed" would leave the two
        // indistinguishable.
        //
        // `tool_calls` is deliberately not here: it fails on the MESSAGE SHAPE
        // one step earlier, and its own journey says so.
        let ending = try self.ending(
            to: completionResponse(saying: Self.answer, finishing: finish),
            named: "finish-\(finish)")

        #expect(ending.seen.contains(Self.task), """
        the request never reached the endpoint, so nothing here is about a finish reason at \
        all — and this arm would pass on a build that sends nothing: \(ending.seen.prefix(400))
        """)
        #expect(ending.status.contains("state: failed"), """
        `finish_reason: "\(finish)"` was read as success. Only `stop` succeeds; anything else \
        failed, which is the weakest honest rule there is: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.finish=\(finish)"), """
        the reason is not QUOTED. The test that named this behaviour never checked it: a build \
        emitting `endpoint.finish=unknown` for every reason it has no rule for passes "failed" \
        and tells the caller nothing they can act on: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }

    @Test func `a finish reason that is empty is failed and not mistaken for absent`() throws {
        // Split out because the empty string cannot be asserted the same way:
        // `endpoint.finish=` is a prefix of every other diagnostic in the
        // family, so the parameterised arm above would match `endpoint.finish=stop`
        // and pass on exactly the build it exists to catch.
        let ending = try self.ending(
            to: completionResponse(saying: Self.answer, finishing: ""), named: "finish-empty")

        #expect(ending.seen.contains(Self.task), "\(ending.seen.prefix(400))")
        #expect(ending.status.contains("state: failed"), """
        an empty finish reason was read as success: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.finish=stop"), """
        an empty finish reason was recorded as `stop`. It is not a reason cowork recognises and \
        filling it in is inventing the one fact the whole verdict rests on: \
        \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }

    @Test func `a status that is not 200 is refused before its body is looked at`() throws {
        // The arm the other status tests cannot be: every one of them answers
        // with a VALID completion, so a build that decodes first and classifies
        // afterwards still reaches `endpoint.http=500` on its way past. This one
        // carries a body no decoder can read at all — so a build that decodes
        // before classifying produces a DIALECT complaint, and a build that
        // classifies first never opens it.
        #expect(canaryIsAbsent)
        let ending = try self.ending(
            to: httpResponse(500, "Internal Server Error", body: Self.garbage),
            named: "status-before-body")

        #expect(ending.seen.contains(Self.task), "\(ending.seen.prefix(400))")
        #expect(ending.status.contains("diagnostic: endpoint.http=500"), """
        the status is not what disqualified this response: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.dialect="), """
        the body of a 500 was handed to the decoder, which complained about its SHAPE. Step 3 \
        runs before step 4: a non-200 is refused on its status and its body is retained \
        without ever being read as a completion. A caller told the body was malformed goes \
        looking for a dialect problem when their provider returned an error: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an error status keeps the provider's own words in the transcript`() throws {
        // Step 3 says the body is RETAINED and never decoded, and retaining it
        // is half a rule until something reads it back. A build that recorded
        // `endpoint.http=500` and threw the body away would pass every arm
        // above while leaving the caller with a number and no idea what the
        // provider actually objected to — which is the whole of what they need
        // to fix it.
        #expect(canaryIsAbsent)
        let ending = try self.ending(
            to: httpResponse(500, "Internal Server Error", body: Self.providerComplaint),
            named: "error-body-kept")

        #expect(ending.status.contains("state: failed"), "\(ending.status.prefix(600))")
        #expect(ending.status.contains("ORDER-PROVIDER-SAID-3c71"), """
        the provider's own account of why it refused was discarded, so a caller reads a bare \
        500 and cannot tell an unloaded model from a bad request from a quota: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.a_response_is_judged_in_one_order_and_stops_at_the_first_disqualifier
