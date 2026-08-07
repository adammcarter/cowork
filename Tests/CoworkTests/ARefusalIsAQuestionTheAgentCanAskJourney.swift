//: @use-case:dispatch.continuation.a_refusal_carries_the_diff_and_names_the_way_through
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.a_refusal_carries_the_diff_and_names_the_way_through`.
///
/// **Cowork asks nobody.** It is a server with no user, and the only honest
/// thing it can do is refuse in a way that says why. So the refusal is not an
/// answer — it is a QUESTION, shaped so the agent can put it to the person:
///
/// ```
///   refused: follow_up.backend_changed
///     the backend that issued this handle is not the one configured now
///       executable   /opt/homebrew/bin/claude → /usr/local/bin/claude
///       credential   env:ANTHROPIC_API_KEY    → env:WORK_KEY
///     resume anyway with acknowledge_changed_backend, or dispatch fresh
/// ```
///
/// Three things have to be in it and this suite pins each one: the field-by-field
/// diff with both ends, the name of the way through, and the two fingerprints
/// without which the way through cannot be constructed. A refusal that says only
/// "no" makes the caller guess, and a caller guessing is a user who is never
/// asked.
///
/// **Cowork will not learn which changes are safe.** That is the whole point of
/// surfacing them, so the suite also pins the negative: nothing in the refusal
/// recommends, ranks or excuses a difference.
@Suite
struct ARefusalIsAQuestionTheAgentCanAskJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a refusal is a question"
    private var handle: String { "Q-ISSUED-BEFORE-THE-MOVE" }

    /// Two things move at once, on purpose: a real diff usually has more than
    /// one line, and a refusal that reported only the first would leave the
    /// caller asking their user half a question.
    private func across() throws -> (predecessor: String, refusal: String) {
        let before = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "asking", ContinuationWorkers.echoing(
                    handle, saying: followUpPayload("\(subject), before"))),
            arguments: ["{task}"],
            environment: ["FOLLOW_UP_MODE": "resume"]))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), before"),
                                             backend: "agent", in: before)
        let after = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "asking", ContinuationWorkers.echoing(
                    handle, saying: followUpPayload("\(subject), after"))),
            arguments: ["--quiet", "{task}"],
            environment: ["FOLLOW_UP_MODE": "echo"]))
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), across"),
                                     in: after)
        return (first.id, refused.reply.text)
    }

    @Test func `carries every field that moved, with both ends of each`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let asked = try across()

        #expect(asked.refusal.contains("args"),
                "the base arguments moved and the diff says so: \(asked.refusal)")
        #expect(asked.refusal.contains("--quiet"),
                """
                and it carries what the value BECAME, not merely that it is different — a \
                caller cannot ask their user about a change they are not shown: \(asked.refusal)
                """)
        #expect(asked.refusal.contains("env") && asked.refusal.contains("FOLLOW_UP_MODE"),
                """
                the second field that moved is in the same diff. Reporting the first and \
                stopping would leave half a question: \(asked.refusal)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `names the way through so the caller has something to come back with`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let asked = try across()

        #expect(asked.refusal.contains(FollowUpRefusal.override),
                """
                the override is named IN the refusal, because the agent's next move is to \
                ask its user "resume anyway, start fresh, or leave it" and then call back: \
                \(asked.refusal)
                """)
        let seen = fingerprints(in: asked.refusal)
        #expect(!seen.predecessor.isEmpty && !seen.current.isEmpty,
                """
                with both fingerprints, or the acknowledgement it names is one nobody can \
                construct — an offer that cannot be taken up is not an offer: \(asked.refusal)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `judges nothing about the difference it is reporting`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let refusal = try across().refusal
        #expect(refusal.contains(FollowUpRefusal.backendChanged),
                """
                the refusal under test is the one that reports a difference, or the words \
                below are absent for the dull reason that there is no diff: \(refusal)
                """)
        let asked = refusal.lowercased()

        // Cowork does not think. A Homebrew upgrade that moves the executable
        // and a credential swap that means a different account are
        // indistinguishable to it, and saying so is the product.
        for judgement in ["probably", "harmless", "safe to", "minor", "cosmetic",
                          "you can ignore", "recommended"] {
            #expect(!asked.contains(judgement),
                    """
                    cowork will not learn which changes are safe: "\(judgement)" is a verdict \
                    on somebody else's configuration, and the decision belongs to the person \
                    the agent is about to ask: \(asked)
                    """)
        }
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_refusal_carries_the_diff_and_names_the_way_through
