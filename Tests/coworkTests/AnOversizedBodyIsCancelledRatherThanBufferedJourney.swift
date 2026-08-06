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
///              handed to the JSON decoder.
///
///   RETENTION  the `CapturedOutput` ceiling that already exists. It decides
///              what survives into the transcript AFTER bytes have arrived, and
///              cannot stop them arriving.
/// ```
///
/// The fixture is deliberately not malformed. It is a perfectly valid
/// completion carrying `finish_reason: "stop"`, with an enormous `content` — so
/// a build that buffers the whole body and then truncates for retention reports
/// it as a SUCCESS with a shortened answer, and nothing anywhere says the
/// machine just held that much memory. There is no way to tell those two builds
/// apart from the transcript alone, which is why this row exists.
@Suite
struct AnOversizedBodyIsCancelledRatherThanBufferedJourney {
    private let stage: JourneyStage

    private static let task = "OVERSIZE-TASK-7ac2: name the smallest prime, and nothing else"

    /// Sixty-four mebibytes of one character, produced on the fly rather than
    /// written to disk. Large enough to cross any ingress bound a reasonable
    /// build would choose, and small enough to send over the loopback inside a
    /// journey's patience.
    ///
    /// The design does not fix the number, so the fixture cannot assert one —
    /// it asserts only that SOME bound exists and that crossing it is an
    /// ending rather than an allocation.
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

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a body larger than the ingress bound ends the dispatch`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "flooding", producing: Self.hugeBody)
        try endpoint.start()
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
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

    @Test func `the station goes on serving after refusing an oversized response`() throws {
        // Crossing the bound CANCELS the request. A build that instead died, or
        // wedged its capture accounting, would pass the assertions above and
        // leave the station unable to take the next dispatch — and the failure
        // would look like a flaky test rather than a resource bug.
        let flooding = try StubEndpoint(stage, named: "flooding-then-serving",
                                        producing: Self.hugeBody)
        try flooding.start()
        let answering = try StubEndpoint(
            stage, named: "answering-after",
            replying: completionResponse(saying: "OVERSIZE-RECOVERED-7ac2 two"))
        try answering.start()
        #expect(flooding.isUp && answering.isUp, "both stubs must be up for this to mean anything")

        _ = try endpointEnding(task: Self.task, backend: "omlx/qwen",
                               in: try stage.endpointConfigured(port: flooding.port),
                               waitingSeconds: 60)
        flooding.stop()

        let after = try endpointEnding(
            task: "OVERSIZE-AFTER-7ac2: name the smallest prime", backend: "omlx/qwen",
            in: try stage.endpointConfigured(port: answering.port))
        answering.stop()

        #expect(after.status.contains("state: succeeded"), """
        an ordinary dispatch after an oversized one did not succeed, so crossing the ingress \
        bound left something behind: \(after.status.prefix(600))
        """)
    }
}
//: @use-case:end dispatch.endpoint.an_oversized_body_is_cancelled_rather_than_buffered
