//: @use-case:dispatch.endpoint.an_oversized_body_is_cancelled_rather_than_buffered
import Foundation
import Testing

/// The journey for `dispatch.endpoint.an_oversized_body_is_cancelled_rather_than_buffered`.
///
/// Round 1, finding 5, and it was a real gap rather than a preference. Two
/// bounds were being conflated:
///
/// ```
///   INGRESS    a maximum on DELIVERED response bytes, counted as they arrive,
///              including an error body and including post-decompression bytes.
///              Crossing it CANCELS the request. Nothing unbounded is ever
///              handed to the JSON decoder. 8 MiB.
///
///   RETENTION  the `CapturedOutput` ceiling that already exists. It decides
///              what survives into the transcript AFTER bytes have arrived, and
///              cannot stop them arriving. 1 MiB per source, by default.
/// ```
///
/// The fixture is deliberately not malformed. It is a perfectly valid
/// completion carrying `finish_reason: "stop"`, with an enormous `content` — so
/// a build that buffers the whole body and then truncates for retention reports
/// it as a SUCCESS with a shortened answer, and nothing anywhere says the
/// machine just held that much memory. There is no way to tell those two builds
/// apart from the transcript alone, which is why this row exists.
///
/// **And the bound is bracketed from BOTH sides.** A test that only proves a
/// huge body is refused is passed by a build whose ingress bound is 64 KiB —
/// which would refuse most real answers and report them as oversize. So one arm
/// sends a body that is large, entirely legal, and larger than the RETENTION
/// ceiling: it must succeed, truncated, exactly as the design says. That arm is
/// what makes the two bounds two things rather than one number used twice.
@Suite
struct AnOversizedBodyIsCancelledRatherThanBufferedJourney {
    private let stage: JourneyStage

    private static let task = "OVERSIZE-TASK-7ac2: name the smallest prime, and nothing else"

    /// Sixty-four mebibytes of one character, produced on the fly rather than
    /// written to disk. Comfortably past the 8 MiB ingress bound, and small
    /// enough to send over the loopback inside a journey's patience.
    ///
    /// Chunked-free and close-delimited: no `Content-Length`, so a build cannot
    /// decline it on a declared size and must count what actually arrives.
    private static let hugeBody = """
    { \
    printf 'HTTP/1.1 200 OK\\r\\nContent-Type: application/json\\r\\nConnection: close\\r\\n\\r\\n'; \
    printf '{"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,'; \
    printf '"message":{"role":"assistant","content":"'; \
    dd if=/dev/zero bs=1048576 count=64 2>/dev/null | tr '\\0' 'a'; \
    printf '"},"finish_reason":"stop"}]}'; \
    }
    """

    /// One mebibyte of answer: past the retention ceiling, nowhere near the
    /// ingress one. A real long answer from a real model, and the shape a build
    /// that used one number for both bounds gets wrong.
    private static let largeButLegalBody = """
    { \
    printf 'HTTP/1.1 200 OK\\r\\nContent-Type: application/json\\r\\nConnection: close\\r\\n\\r\\n'; \
    printf '{"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,'; \
    printf '"message":{"role":"assistant","content":"OVERSIZE-LEGAL-7ac2 two, at length: '; \
    dd if=/dev/zero bs=1048576 count=1 2>/dev/null | tr '\\0' 'b'; \
    printf '"},"finish_reason":"stop"}]}'; \
    }
    """

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a body larger than the ingress bound ends the dispatch`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "flooding", producing: Self.hugeBody)
        try endpoint.start()
        let environment = try stage.endpointConfigured(port: endpoint.port)

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen",
                                        in: environment, waitingSeconds: 60)
        let seen = endpoint.received
        endpoint.stop()

        #expect(seen.contains(Self.task),
                "the request never went out: \(seen.prefix(400))")
        #expect(ending.status.contains("state: failed"), """
        a 64 MiB body was buffered in full, decoded, and its `finish_reason: "stop"` was \
        honoured. The retention ceiling truncates what is KEPT; it cannot stop bytes arriving, \
        so nothing here bounded the memory this response cost: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.oversize"), """
        the ending does not say the response was too large, so a caller sees a failure with no \
        way to tell it from a provider that answered badly: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), """
        the oversized body reached the decoder and its finish reason was honoured: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the bytes that did arrive are kept, and marked as cut short`() throws {
        // Crossing the bound cancels the RECEIVE, and a cancelled receive is a
        // `forcedCutoff` in the vocabulary this repo already has: the bytes are
        // good and what nobody observed is what came after them. Nothing in the
        // row asserted this, so a build that discarded everything it had read on
        // its way to the bound — or that sealed the truncated bytes as a
        // complete `eof` — passed every check written.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "flooding-cutoff", producing: Self.hugeBody)
        try endpoint.start()
        let environment = try stage.endpointConfigured(port: endpoint.port)

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen",
                                        in: environment, waitingSeconds: 60)
        endpoint.stop()

        let page = try outputPage(from: environment, id: ending.id, source: "stdout")
        #expect(page.end == "forced_cutoff", """
        the transcript of a response cut off at the ingress bound says \
        `\(page.end ?? "nothing")`. `eof` would claim the channel ended of its own accord, \
        when cowork is the one that stopped it: \(page.summary)
        """)
        #expect(page.suffix != "complete", """
        a body cowork deliberately cut short is described as a complete suffix: \(page.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a large answer that is under the ingress bound still succeeds`() throws {
        // The bracket from BELOW, and without it every arm above is satisfied
        // by an ingress bound of 64 KiB — which would report most real answers
        // from a real model as oversized, and there would be no test anywhere
        // that noticed. A megabyte is past the RETENTION ceiling and nowhere
        // near the ingress one, so this arm also proves the two bounds are two
        // things: the transcript may be truncated and the dispatch must not be.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "large-but-legal",
                                        producing: Self.largeButLegalBody)
        try endpoint.start()
        let environment = try stage.endpointConfigured(port: endpoint.port)

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen",
                                        in: environment, waitingSeconds: 60)
        endpoint.stop()

        #expect(ending.status.contains("verdict: succeeded (finish_reason_only)"), """
        a one-megabyte answer — legal, complete, and a fifth of the ingress bound — did not \
        succeed. Either the ingress bound is set far below what the design fixed, or the \
        RETENTION ceiling is being enforced as an ingress one and every long answer a real \
        model gives is about to be reported as a failure: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.oversize"), """
        a body well inside the ingress bound was reported as oversized. The retention ceiling \
        decides what is KEPT and never whether the response was acceptable: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the station goes on serving after refusing an oversized response`() throws {
        // Crossing the bound CANCELS the request. A build that instead wedged
        // its capture accounting, or held the allocation it was refusing to
        // make, would pass every assertion above and leave the station unable to
        // take the next dispatch.
        //
        // BOTH DISPATCHES RUN IN ONE SESSION, and that is the whole test.
        // `converse` starts a fresh cowork per conversation, so two calls to
        // `endpointEnding` measure two processes — whatever the oversized
        // response left behind died with the first one, and the second would
        // succeed on a build that leaks every single time. Written the other
        // way, this test could not fail for the reason it names.
        #expect(canaryIsAbsent)
        let flooding = try StubEndpoint(stage, named: "flooding-then-serving",
                                        producing: Self.hugeBody)
        try flooding.start()
        let answering = try StubEndpoint(
            stage, named: "answering-after",
            replying: completionResponse(saying: "OVERSIZE-RECOVERED-7ac2 two"))
        try answering.start()

        let environment = try stage.endpointConfigured(providers: [
            (name: "flooding", port: flooding.port, kind: nil),
            (name: "answering", port: answering.port, kind: nil),
        ])

        let endings = try twoEndpointEndings(
            (task: Self.task, backend: "flooding/qwen"),
            then: (task: "OVERSIZE-AFTER-7ac2: name the smallest prime",
                   backend: "answering/qwen"),
            in: environment)
        flooding.stop()
        answering.stop()

        #expect(endings.first.status.contains("diagnostic: endpoint.oversize"), """
        the first dispatch was not the oversize refusal this test is about, so its second half \
        proves nothing: \(endings.first.status.prefix(600))
        """)
        #expect(endings.second.status.contains("state: succeeded"), """
        an ordinary dispatch, in THE SAME cowork process that had just refused an oversized \
        response, did not succeed — so crossing the ingress bound left something behind in the \
        station: \(endings.second.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.an_oversized_body_is_cancelled_rather_than_buffered
