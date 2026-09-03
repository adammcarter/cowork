//: @use-case:dispatch.endpoint.a_dialect_this_build_does_not_relay_is_refused_by_name
import Foundation
import Testing

/// The journey for `dispatch.endpoint.a_dialect_this_build_does_not_relay_is_refused_by_name`.
///
/// `Provider.Dialect` already loads two shapes and this bite builds one of them.
/// Coverage review found the design silent on the other, and silence here has a
/// specific, bad meaning:
///
/// ```
///   SILENCE MEANS         a row declaring kind = "anthropic" is handed the
///                         OpenAI-compatible request — a POST to a path this
///                         dialect never declared, a body shaped for a
///                         different API, and a bearer where this shape
///                         expects its own header.
///
///   WHICH IS              cowork speaking a protocol it was never told to
///                         speak, to a host somebody configured for a
///                         different one.
/// ```
///
/// So the dispatch is **refused, by name**, saying this build relays
/// `openai_compatible` only. Refused rather than attempted, because a request
/// in the wrong dialect still puts the caller's task and their credential on
/// the wire; and by name rather than generically, because the fix is a
/// one-word difference in their file and a vague refusal sends them looking at
/// their network.
///
/// **The row stays loadable and `capabilities` goes on reporting it.** The
/// configuration is not wrong — it is ahead of what has been built — and
/// refusing it at load would make a user delete a correct row to use an
/// unrelated one. Those two halves pull in opposite directions, which is
/// exactly why both are asserted here.
@Suite
struct ADialectThisBuildDoesNotRelayIsRefusedByNameJourney {
    private let stage: JourneyStage
    /// A listener for the dialect this build does not relay. It exists to prove
    /// a negative: it was up, it was reachable, and it saw nothing.
    private let anthropic: StubEndpoint
    /// The row beside it, on the shape this build does relay.
    private let openAI: StubEndpoint
    private let environment: [String: String]

    private static let task = "DIALECT-TASK-6b19: name the smallest prime, and nothing else"
    private static let answer = "DIALECT-ANSWER-6b19 two"

    init() throws {
        stage = try JourneyStage()
        anthropic = try StubEndpoint(stage, named: "anthropic-shaped",
                                     replying: completionResponse(saying: "DIALECT-WRONG-6b19"))
        try anthropic.start()
        openAI = try StubEndpoint(stage, named: "openai-shaped",
                                  replying: completionResponse(saying: Self.answer))
        try openAI.start()
        // One station holding both, so the refusal and the control differ in
        // exactly one thing: the `kind` on the row.
        environment = try stage.endpointConfigured(providers: [
            (name: "claude", port: anthropic.port, kind: "anthropic"),
            (name: "omlx", port: openAI.port, kind: nil),
        ])
    }

    @Test func `a dispatch to a dialect this build does not relay is refused`() throws {
        #expect(canaryIsAbsent)
        #expect(anthropic.isUp, "the stub never bound, so an empty log proves nothing")

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": Self.task, "backend": "claude/claude-opus-5",
                                             "workspace": NSNull()]) },
        ], environment: environment)
        let answer = try #require(replies[2])

        #expect(answer.isError, """
        a dispatch to a provider on the `anthropic` shape was accepted. This build relays the \
        OpenAI-compatible wire and nothing else, so accepting it means an OpenAI request is \
        about to be sent to a host configured for a different API: \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains("anthropic"), """
        the refusal does not name the DIALECT that cannot be relayed. The fix is one word in \
        the user's own file, and a refusal that does not say which word sends them looking at \
        their network instead: \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains("openai_compatible"), """
        the refusal does not say what this build DOES relay, so a caller is told no and given \
        nothing to change it to: \(answer.text.prefix(400))
        """)
        #expect(!answer.text.contains("no such backend"), """
        a model whose provider IS declared came back as an unknown backend. The row is in the \
        user's own file and answering that it does not exist denies something they can see: \
        \(answer.text.prefix(400))
        """)

        // The half only a listener can settle, and it is in THIS test on
        // purpose. Refusing after building a request is still a refusal;
        // refusing after SENDING one is a disclosure, and the two are
        // indistinguishable from the caller's answer alone. As its own test it
        // would pass today and go on passing on any build that refuses every
        // endpoint dispatch for any reason at all — the vacuous red this repo
        // has had before. Beside an assertion that fails for the right reason,
        // it cannot.
        #expect(anthropic.request.count == 0, """
        the task was sent to the endpoint anyway, in a dialect its host does not speak: \
        \(anthropic.request.summary)
        """)
        #expect(anthropic.isUp, """
        the stub's one connection was consumed, so something reached it and then said nothing. \
        A connection opened is a disclosure the refusal was supposed to come before.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the row stays loadable and capabilities goes on reporting it`() throws {
        // The opposite pull, and the reason this is one journey rather than two.
        // Refusing the row at LOAD would be the easy way to implement the
        // refusal above, and it would take the whole station down over a row
        // that is not wrong — just ahead of what has been built. A user with an
        // `anthropic` provider in their file must still be able to use their
        // `omlx` one.
        #expect(canaryIsAbsent)
        let answer = try capabilityAnswer(from: environment)

        let row = try #require(answer.row("claude"), """
        `capabilities` no longer reports a provider on the `anthropic` shape, so a correct row \
        has become invisible because a later bite has not been built yet: \(answer.raw.prefix(600))
        """)
        #expect(row["transport"] == "endpoint", "\(answer.raw.prefix(600))")
        #expect(row["configuration-admission"] == "accepted", """
        the row is reported as REJECTED configuration. Nothing about it is malformed — cowork \
        simply does not relay this shape yet, and saying the user's file is wrong is a \
        different claim with a different fix: \(answer.raw.prefix(600))
        """)
        #expect(answer.row("omlx") != nil, """
        the provider on the shape this build DOES relay disappeared alongside it: \
        \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the provider beside it on the relayed shape still answers`() throws {
        // The control. Without it every arm above passes on a build that refuses
        // every endpoint dispatch there is, and the suite would be proving that
        // nothing works rather than that one dialect is held back.
        #expect(canaryIsAbsent)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        #expect(!ending.dispatchWasRefused, """
        a provider on the OpenAI-compatible shape was refused too, so the refusal above is not \
        about the dialect at all: \(ending.id.prefix(400))
        """)
        #expect(ending.status.contains("state: succeeded"), """
        the relayed shape does not work in a station that also declares an unrelayed one: \
        \(ending.status.prefix(600))
        """)
        #expect(spokenOnStdout(ending.status).contains(Self.answer), "\(ending.status.prefix(600))")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.a_dialect_this_build_does_not_relay_is_refused_by_name
