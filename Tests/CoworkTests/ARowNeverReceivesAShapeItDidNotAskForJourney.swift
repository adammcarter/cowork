//: @use-case:dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for
import Foundation
import Testing

/// The journey for
/// `dispatch.providers.a_row_never_receives_a_request_shape_it_did_not_ask_for`.
///
/// A `[provider.*]` row that says nothing about `kind` is given the
/// OpenAI-compatible shape and that shape's own chat path — what every local
/// server and most hosted ones speak. Saying nothing is the ordinary case, so
/// the default is not a convenience: it decides what goes on the wire for the
/// majority of rows anybody writes.
///
/// **Why this row needed a journey rather than the unit suite it had.** The
/// suite asserted the default by constructing `Provider` directly:
///
/// ```
///   #expect(Provider(baseURL: "http://127.0.0.1:8062").dialect == .openAICompatible)
/// ```
///
/// which reads `Provider.init`'s OWN default argument. The default a written
/// file actually receives is a second, independent one inside the configuration
/// reader, and the two only happen to agree. Changing the reader's — so that
/// every row omitting `kind` silently became Anthropic — left that assertion
/// green, because it never went near the reader. The row's own verification
/// policy asked for a live demo and a journey all along.
///
/// So the claim is settled where it is spent: a real file, read by the real
/// binary, dispatched to a real listener, and the bytes that arrive are the
/// evidence. A shape nobody asked for cannot survive being read off the wire.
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

    @Test func `a row saying nothing about kind is given the openai-compatible shape`() throws {
        // The rule the reader owns, read off the wire. `kind` is absent, so the
        // request that arrives is the whole assertion: the OpenAI-compatible
        // path, a POST, and a body carrying the task.
        //
        // A row given the Anthropic shape instead would not merely address a
        // different path — this build relays only the OpenAI-compatible dialect
        // and refuses the rest by name, so the dispatch would be REFUSED and
        // the endpoint would see nothing at all. Both halves are asserted,
        // because the refusal and the wrong path are different wrong answers.
        #expect(canaryIsAbsent)
        let station = try station("", named: "unshaped")
        defer { station.endpoint.stop() }
        #expect(station.endpoint.isUp, "\(station.endpoint.trouble)")

        let ending = try endpointEnding(task: Self.task, backend: "shaped/qwen",
                                        in: station.environment)

        #expect(!ending.dispatchWasRefused, """
        a row that said nothing about its shape was refused rather than dispatched. Saying \
        nothing is the ordinary case, and a build that answers it with a dialect it will not \
        relay has made the common spelling unusable: \(ending.status.prefix(600))
        """)
        let sent = station.endpoint.request
        #expect(sent.requestLine == "POST /v1/chat/completions HTTP/1.1", """
        a row declaring no `kind` did not address the OpenAI-compatible shape's own chat path. \
        That default is what every local server speaks, and every real provider answers 400 to \
        anything else: \(sent.summary)
        """)
        #expect(sent.raw.contains(Self.task), """
        the task did not reach the endpoint at all: \(sent.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a declared path wins over the shape's own default`() throws {
        // The other direction of the same rule, and the one that proves the
        // default is a DEFAULT rather than a hardcoded destination: a row that
        // names its own path is sent there.
        #expect(canaryIsAbsent)
        let station = try station(#"chat_path = "v1/somewhere/else""#, named: "repathed")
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
