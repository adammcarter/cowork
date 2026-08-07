//: @use-case:dispatch.continuation.a_model_dispatch_is_refused_by_name
import Foundation
import Testing

/// The journey for `dispatch.continuation.a_model_dispatch_is_refused_by_name`.
///
/// Endpoints are OUT of this bite, and named so nobody assumes otherwise:
///
/// ```
///   endpoints   a model dispatch is one bounded request in this build and
///               keeps no provider continuation handle. Refused by name.
///               Its own bite, and no provider in use returns one today.
/// ```
///
/// **Refused BY NAME is the whole of it.** ADR 016 clause 4's silent
/// degradation is the shape to avoid here: a caller that asked to continue a
/// model dispatch and was quietly handed a fresh one-shot request would get an
/// identifier, an answer, and no way ever to learn that the earlier
/// conversation was not carried forward. The answer would even look right.
///
/// Nothing is contacted. The provider row here points at a port nothing is
/// listening on, which is itself part of the assertion: the refusal is decided
/// from the record and the snapshot, before anything could travel.
@Suite
struct AModelHasNoContinuationToFollowJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a model keeps no handle"

    /// A CLI row to make an ordinary predecessor with, and a provider row whose
    /// host nothing answers on. A dispatch to the model will fail — that is
    /// expected and is not what this suite is about — but its RECORD is a real
    /// endpoint dispatch, which is what `follow_up` has to refuse.
    private func world() throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "clirow", ContinuationWorkers.echoing("E-CLI-HANDLE",
                                                  saying: followUpPayload(subject)))
        return try stage.configured(stage.continuingBackend("agent", running: image) + """
        [provider.stub]
        base_url = "http://127.0.0.1:9/v1"
        kind = "openai_compatible"
        chat_path = "/chat/completions"

        """)
    }

    @Test func `refuses to follow up a model dispatch, by name`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let model = try dispatchedAndSettled(task: followUpPayload("\(subject), one request"),
                                             backend: "stub/tiny-1", in: environment)
        #expect(!model.id.isEmpty,
                "the model dispatch was admitted and recorded, or there is nothing to refuse")

        let refused = try followedUp(model.id, task: followUpPayload("\(subject), continue"),
                                     in: environment)

        #expect(refused.reply.isError,
                """
                a model dispatch is one bounded request and keeps no provider continuation \
                handle. Handing back a fresh request under a lineage pointer is the silent \
                degradation ADR 016 clause 4 forbids: \(refused.reply.text)
                """)
        #expect(refused.reply.text.contains(FollowUpRefusal.endpoint),
                """
                and it is refused BY NAME rather than as a missing handle — the caller learns \
                this is a shape follow_up does not serve, not that this one run was unlucky: \
                \(refused.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `admits no dispatch and contacts nothing when it refuses one`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let model = try dispatchedAndSettled(task: followUpPayload("\(subject), one request"),
                                             backend: "stub/tiny-1", in: environment)
        let before = try dispatchIDsListed(in: environment)

        let refused = try followedUp(model.id, task: followUpPayload("\(subject), continue"),
                                     in: environment)

        #expect(refused.reply.text.contains(FollowUpRefusal.endpoint),
                "the refusal under test, by name: \(refused.reply.text)")
        #expect(try dispatchIDsListed(in: environment).count == before.count,
                """
                the refusal comes before any side effect: for a relay the REQUEST is the \
                disclosure, exactly as the spawn is for an argv backend
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `still follows up an ordinary CLI dispatch under the same configuration`() throws {
        // The control. Without it, a build that refused every follow_up in a
        // configuration containing any provider row would satisfy both
        // assertions above.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), cli"),
                                             backend: "agent", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), cli again"),
                                  in: environment)

        #expect(!next.reply.isError,
                """
                the endpoint refusal is about the PREDECESSOR's transport and nothing else — \
                a provider row sitting in the same file changes nothing: \(next.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_model_dispatch_is_refused_by_name
