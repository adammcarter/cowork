//: @use-case:dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for
import Foundation
import Testing

/// The journey for
/// `dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for`.
///
/// A `[provider.*]` row is spoken to in the dialect it NAMED, or it is not
/// spoken to at all. The suite's name is the rule, and there are two ways to
/// break it — serving a shape nobody wrote, and serving the shape this build
/// happens to speak when the row asked for another.
///
/// **This journey once asserted the first of those.** It read:
///
/// ```
///   a row saying nothing about kind is given the openai-compatible shape
/// ```
///
/// and argued that saying nothing is the ordinary case, so the default decides
/// what goes on the wire for most rows anybody writes. That is true, and it is
/// the reason the default is dangerous rather than the reason it is safe.
/// ADR 008 clause 8 forbids it close to verbatim — *"cowork never falls back to
/// an OpenAI-compatible shape merely because no recognised dialect was
/// supplied"* — and clause 1 says a provider NAMES its dialect. The code
/// disagreed with the record; the record won, on 2026-08-13.
///
/// **What the default actually cost, made concrete by the last test here.**
/// This build relays the OpenAI-compatible dialect and refuses every other by
/// name. So a user who points a row at `https://api.anthropic.com` and forgets
/// `kind` did not get a label wrong: they got their `ANTHROPIC_API_KEY` sent as
/// a bearer token to `/v1/chat/completions`, a body in the wrong schema, and a
/// provider error they would reasonably blame on the provider. Refusing at load
/// costs them one line in a file and tells them which line.
///
/// **Why this needs a journey rather than the unit suite it had.** The suite
/// asserted the reader's behaviour by constructing `Provider` directly:
///
/// ```
///   #expect(Provider(baseURL: "http://127.0.0.1:8062").dialect == .openAICompatible)
/// ```
///
/// which reads `Provider.init`'s OWN default argument, not the configuration
/// reader's. They are two independent defaults that happened to agree, and a
/// change to the reader alone left that assertion green. So the claim is settled
/// where it is spent: a real file, read by the real binary, dispatched at a real
/// listener, and the bytes that arrive — or the socket that stays silent — are
/// the evidence.
@Suite
struct ARowNeverReceivesAShapeItDidNotAskForJourney {
    private let stage: JourneyStage

    /// Conspicuous and inert: a question, never a command.
    private static let task = "SHAPE-TASK-4d17: name the smallest prime, and nothing else"
    private static let answer = "SHAPE-ANSWER-4d17 two"

    init() throws {
        stage = try JourneyStage()
    }

    /// One station whose single provider row is spelled exactly as given.
    private func station(_ row: String, named name: String) throws
        -> (environment: [String: String], endpoint: StubEndpoint)
    {
        let endpoint = try StubEndpoint(stage, named: name,
                                        replying: completionResponse(saying: Self.answer),
                                        servingUpTo: 3)
        try endpoint.start()
        let environment = try stage.configured("""
            [cli.local]
            executable = "/bin/sh"
            args = ["-c", "printf 'a local worker ran'", "{task}"]
            task_delivery = "argv"

            [provider.shaped]
            base_url = "http://127.0.0.1:\(endpoint.port)"
            \(row)

            """)
        return (environment, endpoint)
    }

    /// The dialect every arm below names unless it is about naming another.
    private static let openAI = #"kind = "openai_compatible""#

    @Test func `a row naming the openai-compatible shape addresses that shape's own path`()
        throws {
        // The rule the reader owns, read off the wire: the dialect the row NAMED
        // decides the path, the method and the body — not a guess, and not this
        // build's own preference.
        #expect(canaryIsAbsent)
        let station = try station(Self.openAI, named: "shaped")
        defer { station.endpoint.stop() }
        #expect(station.endpoint.isUp, "\(station.endpoint.trouble)")

        let ending = try endpointEnding(task: Self.task, backend: "shaped/qwen",
                                        in: station.environment)

        #expect(!ending.dispatchWasRefused, """
        a row naming the one dialect this build relays was refused: \(ending.status.prefix(600))
        """)
        let sent = station.endpoint.request
        #expect(sent.requestLine == "POST /v1/chat/completions HTTP/1.1", """
        the row named the OpenAI-compatible shape and did not address that shape's own chat \
        path. Every real provider answers 400 to anything else: \(sent.summary)
        """)
        #expect(sent.raw.contains(Self.task), """
        the task did not reach the endpoint at all: \(sent.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a row saying nothing about kind is refused at load, and reaches no endpoint`()
        throws {
        // ADR 008 clause 8. The endpoint is UP and listening throughout, so
        // "nothing was sent" is a fact about cowork's restraint rather than
        // about there being nowhere to send it.
        //
        // Both halves, because they are different wrong answers: a build that
        // defaulted the row would dispatch happily and the socket would see the
        // task; a build that refused only at DISPATCH would have loaded a file
        // the user believes cowork read and accepted.
        #expect(canaryIsAbsent)
        let station = try station("", named: "unshaped")
        defer { station.endpoint.stop() }
        #expect(station.endpoint.isUp, "\(station.endpoint.trouble)")

        // The handshake, not a dispatch — because the refusal happens BEFORE
        // anything is served, and "before" is the claim. A server that answered
        // `initialize` on this file and refused only at dispatch would have
        // started on a configuration the user believes it read and accepted.
        let replies = try ask([.initialize], environment: station.environment)
        #expect(replies[1] == nil, """
        cowork handshook on a file whose provider names no dialect, so it went on to serve \
        every other row on top of a configuration it could not honour. The dialect selects the \
        request path, the auth shape, the discovery shape and the response parser TOGETHER, so \
        a row pointed at an Anthropic host with `kind` forgotten would have had its API key \
        sent as a bearer token to somebody else's resource: \(replies)
        """)

        // The endpoint is up and listening throughout, so this is a fact about
        // cowork's restraint rather than about there being nowhere to send it.
        #expect(station.endpoint.received.isEmpty, """
        a row nobody gave a dialect still put bytes on the wire: \
        \(station.endpoint.received.prefix(300))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a declared path wins over the shape's own default`() throws {
        // The other direction of the same rule, and the one that proves the
        // dialect's path is a DEFAULT rather than a hardcoded destination: a row
        // that names its own path is sent there.
        #expect(canaryIsAbsent)
        let station = try station("""
            \(Self.openAI)
            chat_path = "v1/somewhere/else"
            """, named: "repathed")
        defer { station.endpoint.stop() }
        #expect(station.endpoint.isUp, "\(station.endpoint.trouble)")

        let ending = try endpointEnding(task: Self.task, backend: "shaped/qwen",
                                        in: station.environment)

        #expect(!ending.dispatchWasRefused, "\(ending.status.prefix(600))")
        #expect(station.endpoint.request.requestLine == "POST /v1/somewhere/else HTTP/1.1", """
        a row that named its own chat path was sent somewhere else. The dialect supplies a \
        default and the file overrides it; a build that ignored the declaration would address \
        a resource the owner did not choose: \(station.endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a shape this build does not relay is refused by name, not approximated`() throws {
        // The closing half of "never receives a shape it did not ask for": a
        // row that asks for something real but unrelayed is told so by name,
        // rather than quietly served the shape this build does happen to speak.
        #expect(canaryIsAbsent)
        let station = try station(#"kind = "anthropic""#, named: "anthropic-shaped")
        defer { station.endpoint.stop() }

        let ending = try endpointEnding(task: Self.task, backend: "shaped/qwen",
                                        in: station.environment)

        #expect(ending.dispatchWasRefused, """
        a row asking for a dialect this build does not relay was dispatched anyway: \
        \(ending.status.prefix(600))
        """)
        #expect(station.endpoint.received.isEmpty, """
        a dialect that is not relayed still put the user's task on the wire: \
        \(station.endpoint.received.prefix(300))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for
