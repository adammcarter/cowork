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

        #expect(fact(Continuation.sent, in: run.followUp) == issued,
                "cowork sent the predecessor's own handle: \(run.followUp)")
        #expect(fact(Continuation.returned, in: run.followUp) == issued,
                "and the same one came back — that IS the witness: \(run.followUp)")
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

        #expect(fact(Continuation.sent, in: run.followUp) == issued,
                "cowork sent the predecessor's own handle: \(run.followUp)")
        #expect(fact(Continuation.returned, in: run.followUp) == substituted,
                """
                the handle that DID come back is recorded beside the verdict, not discarded: \
                a worker that started a new conversation has told the caller which one, and \
                that is the thing they need to follow up next: \(run.followUp)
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
        #expect(fact(Continuation.returned, in: run.followUp) == "none",
                "nothing came back, said as nothing rather than left out: \(run.followUp)")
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
