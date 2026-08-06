//: @use-case:dispatch.endpoint.whatever_arrived_survives_a_transport_fault
import Foundation
import Testing

/// The journey for `dispatch.endpoint.whatever_arrived_survives_a_transport_fault`.
///
/// Round 2, finding 3. A transport fault is step 1 of the acceptance order, and
/// the original wording made it mean "no response exists to judge" — while the
/// ingress rule in the same design counts delivered bytes AS THEY ARRIVE. Both
/// cannot be true, and the honest reading is the second:
///
/// ```
///   NOTHING ARRIVED     a connection nobody answered. "no response" is a claim
///                       of its own and this is the only place it may be made
///
///   SOMETHING ARRIVED   a status line and part of a body, and then the
///   AND THEN A FAULT    connection went. failed — but the status and the bytes
///                       are cowork's own observations and go in the record.
///                       the incomplete body is never decoded as a completion
/// ```
///
/// Collapsing the two makes the record say no response existed when cowork had
/// read one, and throws away the only evidence a caller has about what the
/// provider was in the middle of saying.
@Suite
struct WhatArrivedSurvivesATransportFaultJourney {
    private let stage: JourneyStage

    private static let task = "TRANSPORT-TASK-9e35: name the smallest prime, and nothing else"

    /// `NSURLErrorCannotConnectToHost`. Spelled as the number rather than the
    /// symbol because the number is what the design says goes in the record and
    /// what a caller reads there — a test asserting the symbol would pass on a
    /// build that recorded the symbol's NAME, which is not what any caller
    /// searching a log would find.
    private static let cannotConnect = -1004

    init() throws {
        stage = try JourneyStage()
    }

    /// A 200 whose declared length is far longer than what is sent, and then
    /// the connection closes. Exactly the repro round 2 asked for: response
    /// headers, at least one bounded body chunk, and no settlement.
    private static let headersAndHalfABody = """
    HTTP/1.1 200 OK\r
    Content-Type: application/json\r
    Content-Length: 400\r
    Connection: close\r
    \r
    {"id":"cmpl-red","choices":[{"index":0,"message":{"role":"assistant",\
    "content":"TRANSPORT-PARTIAL-9e35 the answer begins and then
    """

    @Test func `a fault after a status keeps the status and the bytes that arrived`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "interrupted",
                                        replying: Self.headersAndHalfABody)
        try endpoint.start()
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.endpointConfigured(port: endpoint.port)

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)
        let seen = endpoint.received
        endpoint.stop()

        #expect(seen.contains(Self.task),
                "the request never went out: \(seen.prefix(400))")
        #expect(ending.status.contains("state: failed"), """
        an interrupted response did not fail: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.transport="), """
        the fault cowork observed is not named, so a caller cannot tell a dropped connection \
        from a body cowork could not read: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.http=200"), """
        the status line that DID arrive was discarded because the transfer later failed. It \
        is an observation cowork made, and dropping it to keep one word for the ending is how \
        evidence goes missing: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("TRANSPORT-PARTIAL-9e35"), """
        the body bytes that arrived before the fault were thrown away. They are what a caller \
        reads to find out what the provider was in the middle of saying: \
        \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("no_response"), """
        the record claims no response existed, when cowork had read a status line and part of \
        a body: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.finish="), """
        the incomplete body was decoded as a completion anyway: \(ending.status.prefix(600))
        """)

        // The other half of "retained", and the half no assertion above can
        // reach: bytes that survive into the status are not the same thing as a
        // transcript that says what it is. `CaptureEnding` already has the word
        // — a body cut short is `forcedCutoff`, because the bytes are good and
        // what nobody observed is what came after them.
        let page = try outputPage(from: environment, id: ending.id, source: "stdout")
        #expect(page.end == "forced_cutoff", """
        the transcript of an interrupted response is not marked as cut short (it says \
        `\(page.end ?? "nothing")`). A reader takes a partial answer for the whole one, which \
        is the one mistake retaining the bytes was supposed to prevent: \(page.summary)
        """)
        #expect(page.suffix != "complete", """
        the partial body is described as a complete suffix. Only an `eof` earns that word, and \
        this channel did not reach one: \(page.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `nothing arriving is the one place no response may be claimed`() throws {
        // The other half, and the arm that stops the first from passing on a
        // build that simply never claims absence. The port is reserved and
        // deliberately never bound, so the connection is refused outright and
        // there is genuinely nothing to retain.
        #expect(canaryIsAbsent)
        let unbound = try StubEndpoint(stage, named: "nobody-listening",
                                       replying: completionResponse(saying: "never sent"))
        #expect(!unbound.isUp, "something is listening on the port this test needs empty")
        let environment = try stage.endpointConfigured(port: unbound.port)

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        #expect(ending.status.contains("state: failed"), """
        a connection nobody answered did not end the dispatch: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.transport=\(Self.cannotConnect)"), """
        the transport fault is not named BY ITS OWN CODE. A prefix check passes on a build that \
        writes one word for every fault there is, and the whole reason the design records the \
        NSURLError number is that a refused connection (\(Self.cannotConnect)), a host that \
        does not resolve (-1003) and a connection lost mid-body (-1005) are three different \
        fixes. Nothing is listening on this port, so the measured answer is \
        \(Self.cannotConnect) and nothing else: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("no_response"), """
        nothing arrived and the record does not say so. "no response" is a claim of its own, \
        and this is the only case that earns it: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.http="), """
        a status was reported for a connection nothing ever answered: \
        \(ending.status.prefix(600))
        """)
        // The stub's request log is deliberately NOT asserted on here. `nc`
        // never ran, so the file was never created and `received` answers with
        // the empty string it uses for "unreadable" — an assertion that it is
        // empty is true before cowork is even built and can never fail. What
        // makes this arm about cowork is `!unbound.isUp` above: the port is
        // reserved and unbound, so the connection is refused by the kernel.
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.whatever_arrived_survives_a_transport_fault
