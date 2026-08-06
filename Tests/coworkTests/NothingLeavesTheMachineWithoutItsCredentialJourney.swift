//: @use-case:dispatch.endpoint.a_task_never_leaves_the_machine_without_its_credential
import Foundation
import Testing

/// The journey for
/// `dispatch.endpoint.a_task_never_leaves_the_machine_without_its_credential`.
///
/// `Provider.resolvedCredential` already throws `credentialMissing(reference:)`
/// and has no caller anywhere in the build. This row gives it one, at admission,
/// beside the other refusals `Dispatcher` already makes.
///
/// The enforceable line is **before any network task can transmit the body**.
/// Building a `URLRequest` in memory discloses nothing, so that was the wrong
/// line to name — and the only way to hold a build to the right one is to have
/// a listener that was up, was reachable, and saw nothing:
///
/// ```
///   THE GATE      a provider whose credential reference does not resolve
///                 refuses every dispatch to its models
///   THE PROOF     the endpoint's request log is EMPTY, and it is empty
///                 because nothing was sent — not because nothing was
///                 listening. The control arm sends the same task through the
///                 same stub and finds it there.
/// ```
///
/// A credential that resolves but is WRONG is a different thing and cannot be
/// known in advance: it comes back as the provider's own refusal.
@Suite
struct NothingLeavesTheMachineWithoutItsCredentialJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    /// A variable no machine sets and no fixture exports unless a test says so.
    private static let reference = "COWORK_RED_ENDPOINT_TOKEN"
    /// A fake secret, conspicuous enough to find anywhere on the wire.
    private static let secret = "sk-red-CREDENTIAL-VALUE-4b17"
    /// The task, which must be findable in the request log or absent from it —
    /// there is no third answer, and that is the whole row.
    private static let task = "CREDENTIAL-TASK-4b17: name the smallest prime, and nothing else"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "guarded",
                                    replying: completionResponse(saying: "CREDENTIAL-ANSWER-4b17"))
        try endpoint.start()
    }

    private func station() throws -> [String: String] {
        try stage.endpointConfigured(port: endpoint.port, credential: "env:\(Self.reference)")
    }

    @Test func `a credential that does not resolve refuses before the task can travel`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, """
        the stub never bound its port, so an empty request log would prove only that nothing \
        could have arrived anyway: \(endpoint.trouble)
        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch", ["task": Self.task, "backend": "omlx/qwen",
                                             "workspace": NSNull()]) },
        ], environment: try station())
        let answer = try #require(replies[2])

        #expect(answer.isError, """
        a dispatch to a model whose credential is unset was accepted: \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains(Self.reference), """
        the refusal does not name the variable that is missing, so a caller is told the \
        dispatch failed and nothing about which of the two fixes to apply — the unset \
        variable, or the provider that said no: \(answer.text.prefix(400))
        """)
        #expect(!answer.text.contains("no such backend"), """
        a model whose provider IS declared came back as an unknown backend, so the refusal is \
        about the name rather than about the credential: \(answer.text.prefix(400))
        """)
        // The other half of the same gate, in the same test on purpose: a
        // separate suite asserting only that the log is empty would pass today,
        // and would go on passing on any build that refuses every endpoint
        // dispatch for any reason at all.
        #expect(endpoint.received.isEmpty, """
        the task was transmitted to the endpoint even though the credential could not be \
        resolved. The gate is at admission, before any network task can carry the body: \
        \(endpoint.received.prefix(400))
        """)
        #expect(endpoint.isUp, """
        the stub's one connection was consumed, so something reached it and then said nothing. \
        A connection opened is a disclosure the refusal was supposed to come before.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the same task reaches the same endpoint once the credential resolves`() throws {
        // The control, and without it the arm above passes on a build that
        // refuses every endpoint dispatch for any reason at all. Same station,
        // same stub, same task — the only difference is one variable.
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        var environment = try station()
        environment[Self.reference] = Self.secret

        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)

        #expect(!ending.dispatchWasRefused, """
        a resolvable credential was still refused, so nothing above is about the credential: \
        \(ending.id.prefix(400))
        """)
        #expect(endpoint.received.contains(Self.task), """
        the task never reached the endpoint even with its credential set: \
        \(endpoint.received.prefix(400))
        """)
        #expect(endpoint.received.contains(Self.secret), """
        the value that was resolved at admission is not the value the request carried. \
        Resolving once and re-resolving later is two different questions wearing one answer: \
        \(endpoint.received.prefix(400))
        """)
        #expect(ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }
}
//: @use-case:end dispatch.endpoint.a_task_never_leaves_the_machine_without_its_credential
