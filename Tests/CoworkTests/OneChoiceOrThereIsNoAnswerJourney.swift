//: @use-case:dispatch.endpoint.exactly_one_plain_assistant_message_is_an_answer
import Foundation
import Testing

/// The journey for `dispatch.endpoint.exactly_one_plain_assistant_message_is_an_answer`.
///
/// Steps 4, 5 and 6 of the acceptance order, which together decide what may
/// reach a verdict at all:
///
/// ```
///   4  the body is this dialect's completion shape
///   5  EXACTLY ONE choice — zero is nothing to answer with, and two is cowork
///      choosing which answer counts
///   6  the choice is a plain assistant text message
/// ```
///
/// Two choices is the one worth saying out loud. Silently taking `choices[0]`
/// looks harmless and is not: the caller asked one question, the provider
/// returned two answers, and cowork would be picking between them on no
/// evidence — then reporting the winner as though the provider had chosen.
///
/// Nothing here is a preference about strictness. A body that gets past these
/// steps becomes a validated completion, and the reason that type exists is the
/// reason `VerifiedWorkerDeclaration` does: raw JSON must not reach a verdict
/// wearing a statement's clothes.
@Suite
struct OneChoiceOrThereIsNoAnswerJourney {
    private let stage: JourneyStage

    private static let task = "CHOICE-TASK-5da9: name the smallest prime, and nothing else"

    init() throws {
        stage = try JourneyStage()
    }

    private func ending(to body: String, named name: String)
        throws -> (status: String, seen: String)
    {
        let endpoint = try StubEndpoint(stage, named: name,
                                        replying: httpResponse(200, "OK", body: body))
        try endpoint.start()
        #expect(endpoint.isUp,
                "the stub never bound its port, so \(name) proves nothing: \(endpoint.trouble)")
        let environment = try stage.endpointConfigured(port: endpoint.port)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)
        let seen = endpoint.received
        endpoint.stop()
        return (ending.status, seen)
    }

    private static let noChoices = """
    {"id":"cmpl-red","object":"chat.completion","choices":[]}
    """

    private static let twoChoices = """
    {"id":"cmpl-red","object":"chat.completion","choices":[\
    {"index":0,"message":{"role":"assistant","content":"CHOICE-FIRST-5da9 two"},\
    "finish_reason":"stop"},\
    {"index":1,"message":{"role":"assistant","content":"CHOICE-SECOND-5da9 three"},\
    "finish_reason":"stop"}]}
    """

    private static let noMessage = """
    {"id":"cmpl-red","object":"chat.completion","choices":[\
    {"index":0,"finish_reason":"stop"}]}
    """

    private static let notTheAssistant = """
    {"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,\
    "message":{"role":"user","content":"CHOICE-ECHO-5da9 name the smallest prime"},\
    "finish_reason":"stop"}]}
    """

    private static let noFinishReason = """
    {"id":"cmpl-red","object":"chat.completion","choices":[{"index":0,\
    "message":{"role":"assistant","content":"CHOICE-UNFINISHED-5da9 two"}}]}
    """

    private static let anErrorInsteadOfACompletion = """
    {"error":{"message":"CHOICE-PROVIDER-ERROR-5da9 model not loaded","type":"invalid_request"}}
    """

    private static let notEvenJSON = "CHOICE-NOT-JSON-5da9 <html>gateway</html>"

    @Test(arguments: [
        ("no-choices", OneChoiceOrThereIsNoAnswerJourney.noChoices),
        ("two-choices", OneChoiceOrThereIsNoAnswerJourney.twoChoices),
        ("no-message", OneChoiceOrThereIsNoAnswerJourney.noMessage),
        ("not-the-assistant", OneChoiceOrThereIsNoAnswerJourney.notTheAssistant),
        ("no-finish-reason", OneChoiceOrThereIsNoAnswerJourney.noFinishReason),
        ("an-error-object", OneChoiceOrThereIsNoAnswerJourney.anErrorInsteadOfACompletion),
        ("not-even-json", OneChoiceOrThereIsNoAnswerJourney.notEvenJSON),
    ])
    func `a 200 that is not one plain assistant answer is a dialect violation`(
        payload: (name: String, body: String)
    ) throws {
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: payload.body, named: payload.name)

        #expect(ending.seen.contains(Self.task), """
        the request never reached the endpoint, so nothing here is about the body at all: \
        \(ending.seen.prefix(400))
        """)
        #expect(ending.status.contains("state: failed"), """
        a 200 that is not one plain assistant answer produced a non-failed ending. Only steps \
        4 to 6 stand between raw JSON and a verdict: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.dialect="), """
        the ending does not say what was wrong with the body, so a caller cannot tell a \
        provider speaking a different shape from one that answered nothing: \
        \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
        #expect(canaryIsAbsent)
    }

    @Test func `two answers are never narrowed to the first one`() throws {
        // The specific failure worth its own assertion: a build that took
        // `choices[0]` would pass every check above except this one, and would
        // report the first answer as though the provider had chosen it.
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: Self.twoChoices, named: "two-choices-narrowed")

        #expect(ending.seen.contains(Self.task), """
        the request never reached the endpoint, so no two answers were ever returned and this \
        test would pass on a build that sends nothing: \(ending.seen.prefix(400))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.dialect="), """
        two answers did not fail on the dialect's own cardinality rule: \
        \(ending.status.prefix(600))
        """)
        #expect(!spokenOnStdout(ending.status).contains("CHOICE-FIRST-5da9"), """
        the first of two answers became the transcript. Choosing between two answers is \
        cowork deciding which one counts, on no evidence at all: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
    }

    @Test func `a provider's own error body is kept rather than summarised away`() throws {
        // Retained verbatim: it is the provider's answer to the question of why
        // this failed, and it is the only thing that can tell a caller apart
        // from a malformed body.
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: Self.anErrorInsteadOfACompletion,
                                     named: "provider-error-kept")

        #expect(ending.status.contains("CHOICE-PROVIDER-ERROR-5da9"), """
        the provider's own words about the failure were discarded. A provider error body is \
        retained verbatim, as `standardError`, so the machinery that already truncates and \
        says it truncated is what bounds it: \(ending.status.prefix(600))
        """)
    }

    @Test func `exactly one plain assistant answer still succeeds`() throws {
        // The control. Without it every arm above passes on a build that refuses
        // every response it is given.
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: completionBody(saying: "CHOICE-PLAIN-5da9 two"),
                                     named: "exactly-one")

        #expect(ending.status.contains("verdict: succeeded (finish_reason_only)"),
                "\(ending.status.prefix(600))")
        #expect(spokenOnStdout(ending.status).contains("CHOICE-PLAIN-5da9"),
                "\(ending.status.prefix(600))")
    }
}
//: @use-case:end dispatch.endpoint.exactly_one_plain_assistant_message_is_an_answer
