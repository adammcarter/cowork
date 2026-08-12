//: @use-case:dispatch.continuation.the_witness_is_the_handle_that_came_back
import Foundation
import Testing

/// The journey for `dispatch.continuation.the_witness_is_the_handle_that_came_back`.
///
/// **Round 1 caught this design throwing the positive witness away.** Every
/// check the first draft made was pre-launch, on the grounds that an exit code
/// cannot prove a resume — which is true and does not imply that nothing after
/// the launch can. The spike's third finding is the one that matters: a resumed
/// run returns the SAME handle it was given, and a worker that quietly started
/// fresh returns a DIFFERENT one. A mechanical comparison, not a judgement.
///
/// ```
///   after the run    the handle that came back == the handle cowork sent?
///                      yes → a witness, and the OTHER two conditions still
///                            have to hold before anything says `continued`
///                      no  → follow_up.attempted, continuation=unwitnessed,
///                            AND the handle that DID come back, recorded
///                            beside it
/// ```
///
/// This suite pins the comparison itself and the two ways it fails while the
/// run looks perfectly healthy — a different handle, and no handle at all under
/// exit zero. Both are `unwitnessed`, and neither is allowed to borrow the
/// dispatch's own `succeeded` to look like a continuation.
@Suite
struct TheWitnessIsHandleEqualityAndNothingElseJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "the handle that came back"
    private var issued: String { "W-ISSUED-FIRST" }
    private var substituted: String { "W-QUIETLY-STARTED-OVER" }

    private func world(_ name: String, _ body: String) throws -> [String: String] {
        try stage.configured(stage.continuingBackend(
            name, running: try stage.continuationExecutable(name, body)))
    }

    private func chain(_ name: String, _ body: String)
        throws -> (predecessor: String, followUp: String, reply: [String: Any]) {
        let environment = try world(name, body)
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: name, in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                  in: environment)
        return (first.status, next.status, next.reply)
    }

    @Test func `witnesses the continuation when the handle that came back is the one sent`()
        throws {
        // The control, and station 8 is what found it missing. Every other
        // assertion in this suite — and in the acknowledgement and lineage
        // suites beside it — reads `!= continued`, so a build that answered
        // `unwitnessed` to EVERY follow-up there is would have left the whole
        // matrix green while the tool's one positive outcome was unreachable.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try chain("resumes",
                            ContinuationWorkers.echoing(issued, saying: followUpPayload(subject)))

        #expect(fact(Continuation.sent, in: run.followUp) == Continuation.present,
                "cowork sent the predecessor's own handle: \(run.followUp)")
        #expect(fact(Continuation.returned, in: run.followUp) == Continuation.present,
                "and something came back: \(run.followUp)")
        // The EQUALITY, read off the worker rather than off cowork's field.
        // This fixture echoes back whatever handle it was given, so its own
        // transcript naming `issued` proves cowork sent exactly those bytes and
        // exactly those came back — the claim the old `== issued` assertion
        // made, at a layer that discloses nothing, because a worker's own words
        // are already the worker's to publish. Cowork's fields say `present`
        // and `continued`; ADR 003 clause 8 says the bytes are never returned.
        #expect(spokenOnStdout(run.followUp).contains(issued),
                """
                the fixture landed: the resumed run really was handed this handle and really \
                did hand it back. Without this the pair below is satisfied by a build that sent \
                nothing and called it a witness: \(run.followUp)
                """)
        #expect(fact(Continuation.verdict, in: run.followUp) == Continuation.continued,
                """
                so the verdict is `continued`, and this is the ONLY shape that earns it: an \
                unchanged fingerprint, no acknowledgement in the chain, and handle equality: \
                \(run.followUp)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses the witness when a different handle comes back`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try chain("startsover",
                            ContinuationWorkers.startingOver(
                                issued, thenIssuing: substituted,
                                saying: followUpPayload(subject)))

        #expect(fact(Continuation.sent, in: run.followUp) == Continuation.present,
                "cowork sent the predecessor's own handle: \(run.followUp)")
        #expect(fact(Continuation.returned, in: run.followUp) == Continuation.present,
                """
                and a handle DID come back — said, rather than left out. `present` beside \
                `unwitnessed` is exactly "something arrived and it was not ours", which is the \
                whole of what a caller acts on: \(run.followUp)
                """)
        #expect(spokenOnStdout(run.followUp).contains(substituted),
                """
                the fixture landed: the worker really did start a new conversation and name it. \
                The bytes are the WORKER's to publish and not cowork's — the caller never needs \
                them, because `follow_up` takes an id and cowork keeps the handle itself. That \
                the substituted handle is KEPT, and used to launch the next turn, is proved in \
                `AHandleIsPrivateStateAndStatusServesItsPresenceJourney`: \(run.followUp)
                """)
        #expect(fact(Continuation.verdict, in: run.followUp) == Continuation.unwitnessed,
                """
                different handle, no witness. This is the case the whole comparison exists \
                for — a worker that quietly started fresh, under a record that would \
                otherwise have said it continued: \(run.followUp)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses the witness when no handle comes back at all under a clean exit`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try chain("losesit",
                            ContinuationWorkers.losingTheHandle(
                                issued, saying: followUpPayload(subject)))

        #expect(fact("state", in: run.followUp) == "succeeded",
                "the WORK succeeded — exit zero, an ordinary answer: \(run.followUp)")
        #expect(fact(Continuation.verdict, in: run.followUp) == Continuation.unwitnessed,
                """
                and the continuation was still never witnessed. A backend that returns no \
                handle can never earn `continued`, however cleanly it exits — `unwitnessed` \
                is the honest word and the one a caller branches on: \(run.followUp)
                """)
        #expect(fact(Continuation.returned, in: run.followUp) == Continuation.absent,
                """
                nothing came back, said as nothing rather than left out — and `absent` rather \
                than the earlier `none`, so one key never carries words from two vocabularies: \
                its other value is `present`, and a reader branching on one should not have to \
                know the other is spelled differently: \(run.followUp)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps the dispatchs own ending and its continuation verdict apart`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try chain("losesit2",
                            ContinuationWorkers.losingTheHandle(
                                issued, saying: followUpPayload(subject)))

        // The two fields answer different questions and a reader must not be
        // able to derive either from the other. `verdict:` is about the
        // process; `continuation:` is about whether a conversation carried on.
        #expect(fact("verdict", in: run.followUp)?.hasPrefix("succeeded") == true,
                "the process ended cleanly: \(run.followUp)")
        #expect(fact(Continuation.verdict, in: run.followUp) != Continuation.continued,
                """
                a clean ending is not a continuation and never stands in for one — cowork \
                never states what it has not established: \(run.followUp)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.the_witness_is_the_handle_that_came_back
