import Foundation
import Testing

/// The seven-case parity matrix, frozen before the transport is extracted.
///
/// `EndpointRelay.perform()` ends in a chat-specific `judged()`. The catalogue
/// needs the same receive with a different judge above it, so the receive comes
/// out — and that refactor touches shipped, working chat dispatch. These seven
/// must be green before it and green after:
///
/// ```
///   1  oversize outranks cowork's own cancellation      ← THIS SUITE
///   2  a 200 with a lost body is a transport failure    WhatArrivedSurvivesATransportFault
///   3  a redirect is refused where it stands            ARedirectIsRefusedWhereItStands
///   4  a refused body is retained on chat stderr        TheAcceptanceOrderStopsAtTheFirst…
///   5  a valid completion still succeeds                AnEndpointAnswerBecomesTheTranscript
///   6  stopping before the task exists cancels          CoworkStoppedWaitingIsNotTheProvider…
///   7  a local cutoff marks `sawEOF: no`                AnInterruptedTransferIsNeverCalled…
/// ```
///
/// Six of them already have a journey and are the rest of the guard. **They must
/// not be edited to accommodate the refactor** — a parity matrix a refactor is
/// allowed to adjust measures nothing.
///
/// The first is the one a transport-only suite cannot see, and the one this
/// suite adds. Crossing the ingress bound makes cowork cancel its OWN receive,
/// and a cancellation arrives at the delegate as an ordinary `NSURLError`
/// (-999). An extraction that judged the fault code before the bound would
/// report `endpoint.transport=-999`: cowork's own decision, presented to a
/// caller as their provider dropping the connection. The existing oversize
/// journey asserts the right word is PRESENT; nothing anywhere asserted the
/// wrong one is absent, and both diagnostics can travel on one verdict.
///
/// **This suite is expected to pass on the build that ships today.** That is
/// what a frozen parity case is: it is written before the change so it can fail
/// after it.
@Suite
struct OversizeOutranksCoworksOwnCancellationJourney {
    private let stage: JourneyStage

    private static let task = "PARITY-TASK-9f31: name the smallest prime, and nothing else"

    /// Sixty-four mebibytes of one character, close-delimited so nothing can
    /// decline it on a declared size. Comfortably past the 8 MiB ingress bound.
    private static let hugeBody = """
    { \
    printf 'HTTP/1.1 200 OK\\r\\nContent-Type: application/json\\r\\nConnection: close\\r\\n\\r\\n'; \
    printf '{"id":"cmpl-parity","object":"chat.completion","choices":[{"index":0,'; \
    printf '"message":{"role":"assistant","content":"'; \
    dd if=/dev/zero bs=1048576 count=64 2>/dev/null | tr '\\0' 'a'; \
    printf '"},"finish_reason":"stop"}]}'; \
    }
    """

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `names cowork as the one that stopped, never the provider`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "parity-flood", producing: Self.hugeBody)
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.endpointConfigured(port: endpoint.port)

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen",
                                        in: environment, waitingSeconds: 60)

        #expect(endpoint.received.contains(Self.task), """
        the request never went out, so nothing below is about a response: \
        \(endpoint.received.prefix(400))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.oversize"), """
        the ending does not say the response was too large: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.transport"), """
        cowork cancelled its own receive on crossing the ingress bound, and the ending blames \
        the transport for it. A cancellation reaches the delegate as an ordinary NSURLError, so \
        a judge that reads the fault code before the bound names the wrong actor — and the \
        caller is told their provider dropped the connection: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.no_response"), """
        cowork held a status line and part of a body, and the ending says nothing answered: \
        \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
