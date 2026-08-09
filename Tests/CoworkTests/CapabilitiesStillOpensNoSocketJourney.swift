import Foundation
import Testing

/// `capabilities` LOOKS and does not RUN, and that includes not reaching out to
/// a host on a caller's behalf without being asked.
///
/// The existing journey states the row's words —
/// `reachability: not_checked`, no endpoint display beyond scheme, host and port
/// — but it has no listener behind them, so an unsent request and an unbindable
/// port are the same evidence there. That was harmless while nothing in that
/// path could open a socket. It stops being harmless the moment a sibling tool
/// in the same server, over the same snapshot, does.
///
/// ```
///   capabilities   ONE listener, up and reachable, sees nothing
///   catalogue      the SAME listener, the same station, sees the request
/// ```
///
/// The second half is what makes the first mean something: without it this
/// passes on a build whose stub never bound, and on a build that cannot reach
/// loopback at all.
@Suite
struct CapabilitiesStillOpensNoSocketJourney {
    private let stage: JourneyStage
    /// Two connections, so a request cowork sent SECOND would still be recorded
    /// rather than met by a refusal and lost.
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "watched",
                                    replying: modelsResponse(rawIDs: ["red/one"]),
                                    servingUpTo: 2)
        try endpoint.start()
    }

    private func station() throws -> [String: String] {
        try stage.catalogueConfigured(stage.providerRow("served", port: endpoint.port))
    }

    @Test func `answers about an endpoint without contacting it`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, """
        the stub never bound its port, so an empty request log proves only that nothing could \
        have arrived anyway: \(endpoint.trouble)
        """)

        let looked = try capabilityAnswer(from: try station())

        #expect(looked.row("served")?["reachability"] == "not_checked", """
        \(looked.raw.prefix(600))
        """)
        #expect(endpoint.received.isEmpty, """
        `capabilities` opened a socket to a configured endpoint. A look that reaches out is a \
        tool that contacts a host on a caller's behalf without being asked: \
        \(endpoint.received.prefix(400))
        """)
        #expect(endpoint.isUp, """
        the stub's connection was consumed, so something reached it and then said nothing.
        """)

        // The control, in the same test and against the same listener: the
        // tool that IS supposed to ask, asking. Written apart, the assertion
        // above would go on passing on a build that can reach nothing.
        let asked = try catalogueAnswer(from: try station())

        #expect(asked.row("served")?.listing == "catalogue", """
        the control never reached the endpoint either, so the silence above is about the \
        harness rather than about `capabilities`: \(asked.raw.prefix(600))
        """)
        #expect(endpoint.request.count == 1, """
        the listener recorded \(endpoint.request.count) requests across one look and one \
        catalogue. Exactly one of those two tools asks: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }
}
